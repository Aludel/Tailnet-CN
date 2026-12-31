using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Diagnostics;
using System.Text;
using System.Text.RegularExpressions;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using Dict = System.Collections.Generic.Dictionary<string,object>;

namespace TailnetCN {
internal sealed class Phrase {
    public string e { get; set; }
    public string z { get; set; }
    public string p { get; set; }
    public string[] t { get; set; }
    public string f { get; set; }
    public Regex pattern;
}
internal static class ZH {
    internal static string Resource(string name) {
        using(var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using(var reader=new StreamReader(stream,Encoding.UTF8)) return reader.ReadToEnd();
    }
    internal static readonly Phrase[] Rows;
    internal static readonly Dictionary<string,string> Local=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
    internal static readonly List<Phrase> Rules=new List<Phrase>();
    static ZH(){
        Rows=new JavaScriptSerializer().Deserialize<Phrase[]>(Resource("zh-Hans.json"));
        foreach(var e in Rows){
            Local[e.e]=e.z;
            if(e.p.Length>0) {
                e.pattern=new Regex(e.p,RegexOptions.CultureInvariant|RegexOptions.IgnoreCase,TimeSpan.FromMilliseconds(75));
                Rules.Add(e);
            }
        }
    }
    internal static string Clean(string msg){
        string a=msg??"";
        if(a.Length>4096) a=a.Substring(0,4096);
        a=Regex.Replace(a,@"(?i)\b(?:tskey-[A-Za-z0-9_-]+|(?:privkey|nodekey|machinekey|private|mkey|discokey):[A-Za-z0-9:/+=_-]+)","[已隐藏密钥]");
        a=Regex.Replace(a,@"(?i)https?://(?:login|controlplane)\.tailscale\.com/(?:a|auth|login|register)/\S+","[已隐藏登录链接]");
        a=Regex.Replace(a,@"(?i)(?:authorization:\s*(?:bearer|basic)\s+|(?:token|authkey|password|secret)\s*[:=]\s*)\S+","[已隐藏凭据]");
        return a.Trim();
    }
    internal static string Normal(string s){
        return Regex.Replace(s.Trim().Replace('’','\'').Replace('‘','\'').Replace('“','"').Replace('”','"'),@"\s+"," ");
    }
    internal static string Lookup(string s,int depth=0,Func<string,string> unresolved=null) {
        string result;
        if(Local.TryGetValue(s,out result))return result;
        if(depth>3 || s.Length>2300)return null;
        foreach(var r in Rules){
            Match m;
            try {m=r.pattern.Match(s);}catch(RegexMatchTimeoutException){continue;}
            if(!m.Success || m.Groups.Count!=r.t.Length) continue;
            StringBuilder b=new StringBuilder(r.t[0]);
            for(int i=1;i<m.Groups.Count;i++){
                string part=m.Groups[i].Value;
                if(r.f[i-1]=='1') part=Lookup(part,depth+1,unresolved)??(unresolved==null?part:unresolved(part));
                b.Append(part);b.Append(r.t[i]);
            }
            return b.ToString();
        }
        return null;
    }
    internal static string Translate(string raw) {
        string original=Clean(raw), line=Normal(original);
        if(line.Length==0) return "未提供错误详情。";
        string val=Lookup(line);
        if(val!=null)return val;
        string[] parts=original.Split(new[]{'\r','\n'},StringSplitOptions.RemoveEmptyEntries).Take(12).ToArray();
        if(parts.Length>1 && parts.Any(p=>Lookup(Normal(p))!=null))return String.Join("\n",parts.Select(p=>Lookup(Normal(p))??"未收录的提示（"+p+"）"));
        int at=line.LastIndexOf(": ",StringComparison.Ordinal);
        if(at>0) {
            string tail=Lookup(line.Substring(at+2));
            if(tail!=null)return tail+"\n"+line.Substring(0,at);
        }
        int http;
        if(Int32.TryParse(line.Split(' ')[0],out http)&&http>=400&&http<=599)
            return (http>=500?"服务端返回错误":"请求未被接受")+"（HTTP "+http+"）\n"+original;
        return "这条提示暂未收录。以下是原文。\n"+original;
    }
    internal static string Search(string raw) {
        string t=Normal(Clean(raw));
        if(t=="")return "粘贴英文提示或输入关键词，在本机查看对应的中文释义。请勿粘贴密码、密钥或登录链接。";
        string val=Translate(raw);
        if(t.Length<2 || t.Length>=200 || !val.StartsWith("这条提示暂未收录"))return val;
        var lines=Rows.Where(r=>r.e.IndexOf(t,StringComparison.OrdinalIgnoreCase)>=0||r.z.Contains(t)).OrderBy(r=>r.e.Length).Take(24).Select(r=>r.e+"\n"+r.z).ToArray();
        return lines.Length==0?val:String.Join("\n\n",lines);
    }
}
internal sealed class Reply {
    internal int Code;
    internal string Text="",Error="";
    internal string Why(string fallback) {return String.IsNullOrWhiteSpace(Error)?fallback:ZH.Clean(Error);}
}
internal static class TS {
    internal static readonly string Folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),"Tailscale");
    internal static readonly string Cli=Path.Combine(Folder,"tailscale.exe");
    internal static Reply Run(string args,int ms=8500,CancellationToken cancel=default(CancellationToken)) {
#if GALLERY
        throw new InvalidOperationException("The gallery cannot run client commands.");
#else
        if(cancel.IsCancellationRequested)return new Reply{Code=-4};
        if(!File.Exists(Cli))return new Reply {Code=-1,Error="Tailscale client is not installed"};
        try {
            var info=new ProcessStartInfo(Cli,args) {
                UseShellExecute=false,WorkingDirectory=Folder,CreateNoWindow=true,RedirectStandardOutput=true,
                RedirectStandardError=true,RedirectStandardInput=true,StandardOutputEncoding=Encoding.UTF8,StandardErrorEncoding=Encoding.UTF8
            };
            using(var process=Process.Start(info))
            using(cancel.Register(()=>{try{if(!process.HasExited)process.Kill();}catch(InvalidOperationException){}catch(System.ComponentModel.Win32Exception){}})){
                process.StandardInput.Close();
                var output=process.StandardOutput.ReadToEndAsync();
                var err=process.StandardError.ReadToEndAsync();
                if(!process.WaitForExit(ms)) {
                    try{process.Kill();}catch{}
                    return new Reply {Code=-2,Error="Tailscale CLI timed out"};
                }
                if(!Task.WaitAll(new Task[]{output,err},2000))return new Reply {Code=-2,Error="Tailscale CLI timed out"};
                return new Reply {Code=process.ExitCode,Text=output.Result,Error=ZH.Clean(err.Result)};
            }
        }catch(UnauthorizedAccessException){return new Reply{Code=-3,Error="permission denied"};}
        catch{return new Reply{Code=-1,Error="Tailscale CLI unavailable"};}
#endif
    }
    internal static Dict Decode(string raw) {
        try { return new JavaScriptSerializer{MaxJsonLength=16000000}.DeserializeObject(raw) as Dict; } catch {return null;}
    }
    internal static object Field(Dict o,string k){object val;return o!=null&&o.TryGetValue(k,out val)?val:null;}
    internal static string Str(Dict o,string k){return Convert.ToString(Field(o,k),CultureInfo.InvariantCulture)??"";}
    internal static bool Bool(Dict o,string k){return Object.Equals(Field(o,k),true);}
    internal static string[] Items(Dict o,string k){return (Field(o,k) as object[]??new object[0]).OfType<string>().ToArray();}
    internal static State Parse(Reply r){
        State s=new State();
        var raw=Decode(r.Text);
        string state=Str(raw,"BackendState");
        if(String.IsNullOrEmpty(state)){s.Alerts.Add(r.Why(r.Code==0?"Invalid status response":"Failed to query status"));return s;}
        s.Backend=state;s.Version=Str(raw,"Version").Split('-')[0];
        s.Alerts.AddRange(Items(raw,"Health").Select(ZH.Clean));
        var self=Field(raw,"Self") as Dict;
        string id=Str(self,"UserID");
        var user=Field(Field(raw,"User") as Dict,id) as Dict;
        s.Login=Str(user,"LoginName");s.Account=Str(user,"DisplayName");
        s.PictureURL=Str(user,"ProfilePicURL");
        if(self!=null&&self.Count>0)s.Devices.Add(new Device(self,true,id,s.Running));
        var peers=Field(raw,"Peer") as Dict;
        if(peers!=null)s.Devices.AddRange(peers.Values.OfType<Dict>().Select(d=>new Device(d,false,id,s.Running)).OrderByDescending(d=>d.Online).ThenBy(d=>d.Name));
        if(s.Alerts.Count==0){
            if(s.Backend=="NeedsLogin")s.Alerts.Add("Please sign in to establish the connection to your Tailscale network.");
            if(s.Backend=="NeedsMachineAuth")s.Alerts.Add("This device must be approved by an administrator before it can connect to the tailnet.");
            if(s.Backend=="InUseOtherUser")s.Alerts.Add("Tailscale is already in use by another user");
        }
        return s;
    }
    internal static State Status(){return Parse(Run("status --json"));}
    internal static string Ping(Device d){string problem;var answer=Ping(d,out problem);return problem==null?answer:ZH.Translate(problem);}
    internal static string Ping(Device d,out string problem){
        problem=null;
        if(!d.Usable)return "设备当前不在线。";
        var r=Run("ping --c 3 --timeout 3s "+d.IP,12500);
        var line=r.Text.Split('\n').LastOrDefault(x=>x.StartsWith("pong from ",StringComparison.OrdinalIgnoreCase));
        if(line==null){problem=ZH.Clean(r.Why(r.Text.Trim().Length>0?r.Text.Trim():"no reply"));return "";}
        var t=Regex.Match(line,@"(<?[0-9.]+)\s*(ms|µs|μs|s)\s*$");
        return (line.Contains("DERP")?"中继连接":line.Contains("peer-relay")?"设备中继":line.Contains(" via ")?"点对点直连":"已连通")
          +(t.Success?"  ·  "+t.Groups[1].Value+(t.Groups[2].Value=="ms"?" 毫秒":t.Groups[2].Value=="s"?" 秒":" 微秒"):"");
    }
}
internal sealed class State {
    internal string Version="",Login="",Account="",PictureURL="",Backend="Unavailable";
    internal List<string> Alerts=new List<string>();
    internal List<Device> Devices=new List<Device>();
    internal bool Running {get{return Backend=="Running";}}
    internal string Label {get{switch(Backend){
        case "Running":return "已连接";case "Stopped":return "已断开";case "Starting":return "正在连接…";
        case "NeedsLogin":return "需要登录";case "NeedsMachineAuth":return "等待管理员批准";case "InUseOtherUser":return "其他用户正在使用";
        case "Checking":return "正在读取…";default:return "暂不可用";}}}
}
internal sealed class Device {
    internal string Name,IP,IP6,Domain,Id,OS,Expires,UserId,NodeId;
    internal bool Local,Own,Online,Offers,ActiveExit,Target,Tagged;
    internal bool Usable {get{return Online&&!Local&&IP!="";}}
    static string FindIP(string[] values,AddressFamily kind){
        foreach(string v in values){IPAddress addr;if(IPAddress.TryParse(v,out addr)&&addr.AddressFamily==kind)return addr.ToString();}
        return "";
    }
    internal Device(Dict obj,bool local,string owner,bool running) {
        var addresses=TS.Items(obj,"TailscaleIPs");
        IP=FindIP(addresses,AddressFamily.InterNetwork);IP6=FindIP(addresses,AddressFamily.InterNetworkV6);
        Domain=TS.Str(obj,"DNSName").TrimEnd('.');
        Name=Domain.Length>0?Domain.Split('.')[0]:TS.Str(obj,"HostName");
        NodeId=TS.Str(obj,"ID");Id=NodeId!=""?NodeId:IP;
        if(Name=="")Name=IP.Length==0?"未知设备":IP;
        OS=TS.Str(obj,"OS");if(OS=="windows")OS="Windows";if(OS=="macOS"||OS=="darwin"||OS=="macos")OS="macOS";
        UserId=TS.Str(obj,"UserID");Local=local;Own=owner!=""&&UserId==owner;Online=running&&(TS.Bool(obj,"Online")||(local&&TS.Field(obj,"Online")==null));
        ActiveExit=TS.Bool(obj,"ExitNode");Offers=TS.Bool(obj,"ExitNodeOption");
        Target=TS.Str(obj,"TaildropTarget")=="1";Tagged=TS.Items(obj,"Tags").Length>0;
        DateTimeOffset expiry;
        Expires="永不过期";
        if(DateTimeOffset.TryParse(TS.Str(obj,"KeyExpiry"),CultureInfo.InvariantCulture,DateTimeStyles.AssumeUniversal,out expiry)&&expiry.Year>1970){
            var now=DateTimeOffset.Now;var delta=expiry-now;int months=(expiry.Year-now.Year)*12+expiry.Month-now.Month;
            if(now.AddMonths(months)>expiry)months--;
            Expires=delta.TotalSeconds<=0?"已过期":months>0?months+" 个月后":delta.Days>0?delta.Days+" 天后":delta.TotalHours>=1?(int)delta.TotalHours+" 小时后":"不到一小时";
        }
    }
}
}
