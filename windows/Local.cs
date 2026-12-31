using System;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Diagnostics;
using System.Text.RegularExpressions;
using System.Linq;
using System.Collections.Generic;
using System.Web.Script.Serialization;

namespace TailnetCN {
internal sealed class Notice {
    internal string Original, Value;
    internal bool Machine, Skipped, Missing;
    internal string Heading {
        get { return Machine ? (Skipped?"中文释义（部分离线机翻）":"中文释义（离线机翻）") : "中文释义"; }
    }
    internal string Display {
        get {
            string result=(Machine ? (Skipped?"部分离线机翻\n":"离线机翻\n"):"")+Value;
            return String.IsNullOrEmpty(Original)||result.Contains(Original) ? result : result+"\n\n原文\n"+Original;
        }
    }
}
// Match known phrases and their nested causes first, translating only the remaining spans.
internal sealed class TranslationPlan {
    internal readonly List<string> Pending=new List<string>();
    internal readonly string Source, Template;
    internal readonly string Marker=Guid.NewGuid().ToString("N");
    internal readonly bool Search;
    internal string Key(int i) { return Marker+"["+i+"]"; }
    static bool English(string s) {
        var plain=Regex.Replace(s,@"(?i)https?://\S+|\[[^\]]*已隐藏[^\]]*\]|\b[\w.-]+\.[a-z]{2,}\b","");
        return plain.Length>=3 && Regex.IsMatch(plain,@"[A-Za-z]{2,}");
    }
    string Missing(string raw) {
        if(!English(raw))return raw;
        int index=Pending.IndexOf(raw);
        if(index<0){ index=Pending.Count;Pending.Add(raw); }
        return Key(index);
    }
    string BuildLine(string raw) {
        var s=ZH.Normal(raw);
        string match=ZH.Lookup(s,0,Missing);
        if(match!=null)return match;
        int at=s.LastIndexOf(": ",StringComparison.Ordinal);
        if(at>0 && at+2<s.Length) {
            string tail=ZH.Lookup(s.Substring(at+2),0,Missing);
            if(tail!=null) {
                string prefix=s.Substring(0,at);
                return (prefix.Contains(" ")?Missing(prefix):prefix)+"\n"+tail;
            }
        }
        return Missing(raw);
    }
    internal TranslationPlan(string raw,bool search=false) {
        Source=ZH.Clean(raw);Search=search;
        if(Source.Length==0){Template=ZH.Search("");return;}
        var lines=Source.Split(new[]{'\r','\n'},StringSplitOptions.RemoveEmptyEntries);
        Template=String.Join("\n",lines.Select(BuildLine));
        if(Pending.Count==0 && search && Template==Source)Template=ZH.Search(Source);
    }
    internal string Matches() {
        if(!Search || Source.Length<2 || Source.Length>90 || Source.Contains("\n"))return "";
        var q=ZH.Normal(Source);
        var hits=ZH.Rows.Where(r=>r.e.IndexOf(q,StringComparison.OrdinalIgnoreCase)>=0||r.z.Contains(q)).OrderBy(r=>r.e.Length).Take(4).Select(r=>r.e+"  ·  "+r.z).ToArray();
        return hits.Length==0?"":"\n\n相关词条\n"+String.Join("\n",hits);
    }
}
// A single isolated, short-lived process. Text goes only through anonymous pipes; no disk cache.
internal sealed class LocalTranslator:IDisposable {
    static readonly string Root=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"Offline");
    static readonly string Runtime=Path.Combine(Root,"Runtime","python.exe");
    static readonly string Worker=Path.Combine(Root,"Translate.py");
    internal static bool Ready {
        get { return File.Exists(Runtime)&&File.Exists(Worker)&&File.Exists(Path.Combine(Root,"Engine","model","model.bin"))
                    &&File.Exists(Path.Combine(Root,"Engine","sentencepiece.model"))&&File.Exists(Path.Combine(Root,"Runtime","python314._pth")); }
    }
    readonly SemaphoreSlim gate=new SemaphoreSlim(1,1);
    readonly CancellationTokenSource done=new CancellationTokenSource();
    readonly Timer idle;
    readonly int idleMs;
    Process child;
    volatile bool disposed;
    long last=0;
    internal LocalTranslator(int idleMilliseconds=40000) {
        idleMs=idleMilliseconds;
        idle=new Timer(Expire,null,Timeout.Infinite,Timeout.Infinite);
    }
    void Expire(object sender) {
        if(!gate.Wait(0))return;
        try {
            if(disposed)return;
            var left=idleMs-(Stopwatch.GetTimestamp()-last)*1000/Stopwatch.Frequency;
            if(left<=0)Stop();else try{idle.Change((int)left,Timeout.Infinite);}catch(ObjectDisposedException){}
        } finally {gate.Release();}
    }
    void Stop(){
        var p=child;child=null;
        if(p==null)return;
        try{p.StandardInput.Close();}catch{}
        try{if(!p.HasExited)p.Kill();}catch{}
        try{p.Dispose();}catch{}
    }
    internal bool Active {get {var p=child;try{return p!=null&&!p.HasExited;}catch{return false;}}}
    void Start() {
        if(Active)return;
        Stop();
        if(disposed||!Ready)throw new InvalidOperationException();
        var info=new ProcessStartInfo(Runtime,"-I -B -S -u -X utf8 \""+Worker+"\""){
            WorkingDirectory=Root,UseShellExecute=false,CreateNoWindow=true,
            RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true,
            StandardOutputEncoding=Encoding.UTF8,StandardErrorEncoding=Encoding.UTF8
        };
        var system=Environment.SystemDirectory;
        var windows=Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        info.EnvironmentVariables.Clear();
        info.EnvironmentVariables["SystemRoot"]=windows;
        info.EnvironmentVariables["WINDIR"]=windows;
        info.EnvironmentVariables["PATH"]=Path.GetDirectoryName(Runtime)+";"+system+";"+windows;
        info.EnvironmentVariables["TEMP"]=Path.GetTempPath();
        info.EnvironmentVariables["TMP"]=Path.GetTempPath();
        child=new Process{StartInfo=info};
        child.ErrorDataReceived+=delegate{};
        if(!child.Start())throw new IOException();
        child.BeginErrorReadLine();
    }
    async Task<string> Exchange(string text,CancellationToken token) {
        token.ThrowIfCancellationRequested();
        Start();
        var serializer=new JavaScriptSerializer{MaxJsonLength=80000};
        var input=Encoding.UTF8.GetBytes(serializer.Serialize(text)+"\n");
        var pipe=child.StandardInput.BaseStream;
        await pipe.WriteAsync(input,0,input.Length,token).ConfigureAwait(false);
        await pipe.FlushAsync(token).ConfigureAwait(false);
        var read=child.StandardOutput.ReadLineAsync();
        var cancel=Task.Delay(15000,token);
        if(await Task.WhenAny(read,cancel).ConfigureAwait(false)!=read) {
            Stop();
            try{await read.ConfigureAwait(false);}catch{}
            token.ThrowIfCancellationRequested();
            throw new TimeoutException();
        }
        var reply=await read.ConfigureAwait(false);
        if(String.IsNullOrEmpty(reply)||reply.Length>80000)throw new IOException();
        var record=serializer.Deserialize<Dictionary<string,object>>(reply);
        if(record==null||!TS.Bool(record,"ok"))return null;
        var zh=ZH.Clean(TS.Str(record,"zh"));
        return zh.Length==0||zh==text?null:zh;
    }
    async Task<Notice> Work(TranslationPlan plan,CancellationToken token) {
        token.ThrowIfCancellationRequested();
        Notice answer=new Notice{Value=plan.Template,Original=plan.Source};
        if(plan.Pending.Count==0)return answer;
        bool acquired=false, error=false;
        try{
            if(!Ready)throw new FileNotFoundException();
            acquired=await gate.WaitAsync(16000,token).ConfigureAwait(false);
            if(!acquired)throw new TimeoutException();
            idle.Change(Timeout.Infinite,Timeout.Infinite);
            using(var timeout=CancellationTokenSource.CreateLinkedTokenSource(token)){
                timeout.CancelAfter(16500);
                for(int j=0;j<plan.Pending.Count;j++){
                    timeout.Token.ThrowIfCancellationRequested();
                    if(j>=64)throw new TimeoutException();
                    string original=plan.Pending[j];
                    var translated=await Exchange(original,timeout.Token).ConfigureAwait(false);
                    if(translated==null)answer.Skipped=true;
                    else answer.Machine=true;
                    answer.Value=answer.Value.Replace(plan.Key(j),translated??original);
                }
            }
        } catch {
            if(acquired)Stop();
            token.ThrowIfCancellationRequested();
            error=true;answer.Skipped=true;
        } finally {
            if(acquired) {
                last=Stopwatch.GetTimestamp();
                if(disposed)Stop();else try{idle.Change(idleMs,Timeout.Infinite);}catch(ObjectDisposedException){}
                gate.Release();
            }
        }
        if(error)for(int j=0;j<plan.Pending.Count;j++)answer.Value=answer.Value.Replace(plan.Key(j),plan.Pending[j]);
        if(answer.Machine)answer.Value=answer.Value.Replace("。）","）");
        string matches=plan.Matches();
        answer.Missing=error;
        if(answer.Skipped&&!error&&answer.Value!=plan.Source)answer.Value+="\n部分内容未能可靠翻译，已保留原文。";
        if(!answer.Machine && answer.Value==plan.Source) {
            answer.Value=error?"离线翻译暂不可用。请检查本地组件。":"未能可靠翻译这条提示。";
            if(!error && matches.Length>0)answer.Value=matches.TrimStart();
            else answer.Value+=matches;
        } else {
            if(error)answer.Value+="\n部分提示暂时无法离线翻译。";
            answer.Value+=matches;
        }
        return answer;
    }
    internal async Task<Notice> Explain(string raw,bool search=false,CancellationToken token=default(CancellationToken)) {
        using(var linked=CancellationTokenSource.CreateLinkedTokenSource(token,done.Token)){
            var cancel=linked.Token;
            var plan=await Task.Run(()=>new TranslationPlan(raw,search),cancel).ConfigureAwait(false);
            return await Work(plan,cancel).ConfigureAwait(false);
        }
    }
    public void Dispose(){
        if(disposed)return;
        disposed=true;
        done.Cancel();
        idle.Dispose();
        if(!gate.Wait(0))return;
        try{Stop();}finally{gate.Release();}
    }
    internal static int Check(){
        if(!Ready)return 50;
        using(var local=new LocalTranslator()){
            var exact=local.Explain("Tailscale failed to set the DNS configuration of your device: permission denied").GetAwaiter().GetResult();
            if(exact.Machine||local.Active||!exact.Value.Contains("权限不足"))return 51;
            const string sample="The relay link stopped responding after the computer woke up. Check lab-pc at 09:42 (0x80004005).";
            var result=local.Explain(sample).GetAwaiter().GetResult();
            if(!result.Machine||result.Skipped||!result.Value.Contains("中继")||!result.Value.Contains("lab-pc")||
               !result.Value.Contains("09:42")||!result.Value.Contains("0x80004005")||!result.Display.Contains(sample))return 52;
            return 0;
        }
    }
}
}
