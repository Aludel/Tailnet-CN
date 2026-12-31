using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace TailnetCN {
// A transfer is confined to a single device and a single signed-in owner.
// Only failed or unfinished entries keep an absolute path for the next attempt.
internal enum DropStep { Waiting, Sending, Sent, Failed, NotSent }
internal sealed partial class DropFile {
    internal string Source;
    internal readonly string Name;
    internal string ReceiveName;
    internal readonly long Size, Modified;
    internal DropStep Step;
    internal string Reason="",Original="";
    internal string ReviewName {get{return Name==ReceiveName?Name:Name+"  →  "+ReceiveName;}}
    internal DropFile(FileInfo info) {
        Source=info.FullName;Name=ReceiveName=info.Name;
        Size=info.Length;Modified=info.LastWriteTimeUtc.Ticks;
    }
    internal bool Unchanged(){
        var f=new FileInfo(Source);
        return f.Exists && (f.Attributes&(FileAttributes.Directory|FileAttributes.ReparsePoint|FileAttributes.Device))==0 &&
               f.Length==Size && f.LastWriteTimeUtc.Ticks==Modified;
    }
}

internal sealed class DropSelectionError:Exception {
    internal DropSelectionError(string message):base(message){}
}

internal sealed partial class DropBatch {
    internal readonly Device To;
    internal readonly DropFile[] Files;
    internal int Succeeded, Attempted, AttemptSize;
    internal DropFile Active;
    internal string Stopped="";
    internal int Remaining {get{return Files.Length-Succeeded;}}
    internal DropFile[] Pending {get{return Files.Where(x=>x.Step!=DropStep.Sent).ToArray();}}

    internal static bool CanSend(Device d){
        return d!=null && d.Own && !d.Tagged && d.Usable && d.Target &&
            !String.IsNullOrEmpty(d.NodeId) && !String.IsNullOrEmpty(d.UserId);
    }
    internal static bool SamePeer(Device expected,Device d){
        return d!=null && !d.Local && d.Own && !d.Tagged &&
               d.NodeId==expected.NodeId && d.UserId==expected.UserId && d.IP==expected.IP;
    }
    internal static bool Available(State s,Device expected){
        return s.Running && s.Devices.Any(d=>SamePeer(expected,d)&&CanSend(d));
    }
    DropBatch(Device d,DropFile[] entries){To=d;Files=entries;}

    // Validate the whole selection before asking for confirmation. No recursion,
    // partial submission, expansion of environment variables or shell invocation.
    internal static DropBatch Prepare(Device target,string[] paths) {
        if(!CanSend(target))throw new DropSelectionError("这台设备暂时无法接收文件，请刷新后重试。");
        if(paths==null || paths.Length==0)throw new DropSelectionError("请选择要发送的文件。");
        var distinct=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var result=new List<DropFile>();
        foreach(string path in paths){
            if(String.IsNullOrWhiteSpace(path) || path.Length<4 || path[1]!=':' ||
               (path[2]!='\\' && path[2]!='/') || path.IndexOf(':',2)>=0 ||
               path.IndexOfAny(new[]{'"','*','?','\0'})>=0)
                throw new DropSelectionError("请从资源管理器选择本机磁盘上的文件。");
            try {
                var info=new FileInfo(path);
                if(!distinct.Add(info.FullName))continue;
                if(Directory.Exists(info.FullName))
                    throw new DropSelectionError("选择中有文件夹。请直接多选其中的文件，或将文件夹压缩后发送。");
                if(!info.Exists)throw new DropSelectionError("有文件不存在或无法访问，请重新选择。");
                if((info.Attributes&(FileAttributes.Device|FileAttributes.ReparsePoint))!=0)
                    throw new DropSelectionError("选择中有链接或占位文件，请选择已下载到本机的普通文件。");
                if(Regex.IsMatch(info.Name,@"[\p{Cc}\u2028-\u202e\u2066-\u2069]") || info.Name.EndsWith(" ") || info.Name.EndsWith("."))
                    throw new DropSelectionError("有文件名无法准确显示，请重命名后再发送。");
                result.Add(new DropFile(info));
            }catch(DropSelectionError){throw;}
             catch(Exception){throw new DropSelectionError("有文件无法读取。请检查路径、文件名及读取权限，再重新选择。");}
        }
        // Different folders can contain files with identical names. Preserve the
        // first, reserve all originals and show each alternate name before sending.
        var comparer=StringComparer.OrdinalIgnoreCase;
        var reserved=new HashSet<string>(result.Select(f=>f.Name.Normalize()),comparer);
        var counts=new Dictionary<string,int>(comparer);
        foreach(var entry in result){
            string key=entry.Name.Normalize();
            int sequence;
            if(counts.TryGetValue(key,out sequence)) {
                var main=Path.GetFileNameWithoutExtension(entry.Name);
                var ext=Path.GetExtension(entry.Name);
                do{entry.ReceiveName=main+" ("+(++sequence).ToString(CultureInfo.InvariantCulture)+")"+ext;}
                while(!reserved.Add(entry.ReceiveName.Normalize()));
            }else sequence=1;
            counts[key]=sequence;
            if(Encoding.UTF8.GetByteCount(entry.ReceiveName)>255)
                throw new DropSelectionError("有文件名过长，请缩短后重新选择。");
        }
        return new DropBatch(target,result.ToArray());
    }
    internal static string Arguments(DropFile item,Device destination){
        string rename=item.Name==item.ReceiveName?"":" --name \""+item.ReceiveName+"\"";
        return "file cp --update-interval 0"+rename+" \""+item.Source+"\" "+destination.IP+":";
    }
    internal static Reply CopyOne(DropFile item, Device destination,CancellationToken token,
                                   Func<State> current,Func<string,int,CancellationToken,Reply> run){
        token.ThrowIfCancellationRequested();
        if(!Available(current(),destination))return new Reply{Code=-5};
        token.ThrowIfCancellationRequested();
        try {
            if(!item.Unchanged())return new Reply{Code=-6};
            // Do not send a later version under an earlier confirmation. Keep a
            // read handle during the CLI handoff to prevent a write or rename.
            using(var guard=new FileStream(item.Source,FileMode.Open,FileAccess.Read,FileShare.Read)){
                if(guard.Length!=item.Size || !item.Unchanged())return new Reply{Code=-6};
                token.ThrowIfCancellationRequested();
                return run(Arguments(item,destination),Timeout.Infinite,token);
            }
        }catch(UnauthorizedAccessException){return new Reply{Code=-3};}
         catch(IOException){return new Reply{Code=-7};}
    }
    internal static Reply CopyOne(DropFile item,Device destination,CancellationToken token){
        return CopyOne(item,destination,token,TS.Status,TS.Run);
    }
    static void RecordIssue(DropFile item, Reply result) {
        item.Step=DropStep.Failed;
        switch(result.Code) {
          case -6: item.Reason="文件已更改或移走，请重新选择";break;
          case -7: item.Reason="文件被占用或已移走";break;
          case -3: item.Reason="没有读取文件的权限";break;
          case -2: item.Reason="未收到完成确认，请先检查接收设备";break;
          default:
            item.Reason="传输失败";
            if(!String.IsNullOrWhiteSpace(result.Error)){
                var safe=result.Error.Replace(item.Source,"[文件]").Replace(item.Source.Replace('\\','/'),"[文件]");
                item.Original=ZH.Clean(Regex.Replace(safe,@"(?i)[a-z]:[\\/][^\r\n]*","[文件]"));
            }
            break;
        }
    }

    // The dispatcher owns all visible state. Only file I/O and the CLI are
    // sent to the thread pool. A retry never includes a successful file.
    internal async Task SendPending(Func<DropFile,Device,CancellationToken,Reply> send,
                                    Action repaint,CancellationToken token){
        DropFile[] work=Pending;
        Attempted=0;AttemptSize=work.Length;Stopped="";
        foreach(var f in work){f.Step=DropStep.Waiting;f.Reason="";f.Original="";}
        foreach(var item in work) {
            if(token.IsCancellationRequested){Stopped="已停止发送";break;}
            Active=item;item.Step=DropStep.Sending;repaint();
            Reply result;
            try { result=await Task.Run(()=>send(item,To,token),token); }
            catch(OperationCanceledException){result=new Reply{Code=-4};}
            catch(Exception){result=new Reply{Code=-1};}
            Active=null;
            if(result.Code==0){item.Step=DropStep.Sent;item.Source=null;Succeeded++;}
            else if(token.IsCancellationRequested||result.Code==-4) {
                Stopped="已停止发送";item.Step=DropStep.NotSent;item.Reason="发送中断，请先检查接收设备";break;
            }else if(result.Code==-5) {
                Stopped="接收设备已变更或不可用";item.Step=DropStep.NotSent;item.Reason=Stopped;break;
            }else RecordIssue(item,result);
            Attempted++;
        }
        foreach(var f in work)if(f.Step==DropStep.Waiting){f.Step=DropStep.NotSent;f.Reason="未发送";}
        repaint();
    }
    internal void ClearPaths(){
        foreach(var f in Files)f.Source=null;
    }
}
}
