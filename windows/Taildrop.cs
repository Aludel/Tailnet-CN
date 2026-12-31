using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;

namespace TailnetCN {
// A test panel has no live client. Its fixture may supply a simulated picker,
// review and transport without reaching the live Tailscale process.
internal interface ITaildrop {
    string[] Pick(Window owner,OpenFileDialog picker);
    bool Approve(Window owner,Window dialog);
    Reply Copy(DropFile item,Device destination,CancellationToken token);
}
internal sealed class TaildropClient:ITaildrop {
    public string[] Pick(Window owner,OpenFileDialog picker){
        return picker.ShowDialog(owner)==true?picker.FileNames:null;
    }
    public bool Approve(Window owner,Window dialog){
        dialog.Owner=owner;
        return dialog.ShowDialog()==true;
    }
    public Reply Copy(DropFile item,Device destination,CancellationToken token){
        return DropBatch.CopyOne(item,destination,token);
    }
}

internal sealed partial class Panel {
    readonly ITaildrop transferClient;
    DropBatch transfer;
    CancellationTokenSource transferStop;
    bool choosing,preparing,detailsOpen;
    int detailPage;
    FrameworkElement dropArea;
    Action paintTransfer;

    bool ReadyToChoose(Device d) {
        return !closed && !busy && !sending && !preparing && !choosing && page==0 &&
            transferClient!=null && DropBatch.CanSend(d) && selected==d.Id && DropBatch.Available(state,d);
    }
    void ChooseFiles(Device device){
        if(!ReadyToChoose(device))return;
        string[] input=null;
        choosing=true;
        try {
            var picker=new OpenFileDialog{
                Title="选择发送给 "+device.Name+" 的文件",Multiselect=true,CheckFileExists=true,
                CheckPathExists=true,DereferenceLinks=false,RestoreDirectory=true,Filter="所有文件|*.*"
            };
            input=transferClient.Pick(W,picker);
        }catch{Message("无法打开文件选择窗口。请重试，或将文件直接拖入传输区。");}
        finally{choosing=false;}
        if(input!=null && input.Length>0)QueueFiles(device,input);
    }
    void QueueFiles(Device device,string[] paths){
        if(!ReadyToChoose(device)||paths==null||paths.Length==0)return;
        StartTransfer(device,(string[])paths.Clone(),null);
    }
    bool StillSelected(Device d) {
        return !closed && page==0 && !busy && !sending && selected==d.Id && DropBatch.Available(state,d);
    }
    async void StartTransfer(Device device,string[] paths,DropBatch retry) {
        if(!ReadyToChoose(device)||(retry!=null&&retry!=transfer))return;
        preparing=true;
        DropBatch next=null;
        try {
            // Return from Explorer's OLE Drop handler before opening a modal window.
            await Dispatcher.Yield(DispatcherPriority.Background);
            if(!StillSelected(device))return;
            next=retry??await Task.Run(()=>DropBatch.Prepare(device,paths));
            if(!StillSelected(device)||(retry!=null&&retry!=transfer)){
                if(!closed)Toast("接收设备已变化，请重新选择。");return;
            }
            DropFile[] pending=next.Pending;
            if(pending.Length==0)return;
            var dialog=CreateReview(device,pending.Select(x=>x.ReviewName).ToArray(),
                                     pending.Select(x=>x.Size).ToArray(),retry!=null);
            if(!transferClient.Approve(W,dialog))return;
            if(!StillSelected(device)||(retry!=null&&retry!=transfer)){
                if(!closed)Message("接收设备已变化，本批文件未发送。请确认设备后重试。");return;
            }
            if(transfer!=null&&transfer!=next)transfer.ClearPaths();
            transfer=next;detailsOpen=false;detailPage=0;
            sending=true;preparing=false;
            using(var cancel=new CancellationTokenSource()){
                transferStop=cancel;
                try {
                    Render();RevealDrop();
                    await next.SendPending(transferClient.Copy,UpdateTransfer,cancel.Token);
                }finally{
                    transferStop=null;sending=false;
                    if(!closed){
                        detailsOpen=next.Remaining>0;
                        Render();
                        if(transfer==next) {
                            if(page!=0 || selected!=device.Id)Toast(Summary(next)+"  ·  "+device.Name);
                            else RevealDrop();
                        }
                    }
                }
            }
        }catch(DropSelectionError problem){Message(problem.Message);}
         catch(Exception){Message("未能完成这次传输，请检查文件和接收设备后重试。");}
        finally{
            preparing=false;
            if(next!=null && next!=transfer)next.ClearPaths();
        }
    }

    void StopTransfer(){
        if(!sending||transferStop==null||transferStop.IsCancellationRequested)return;
        transferStop.Cancel();UpdateTransfer();
    }
    void ForgetTransfer() {
        if(transferStop!=null)transferStop.Cancel();
        if(!sending&&transfer!=null)transfer.ClearPaths();
        transfer=null;detailsOpen=false;detailPage=0;
        UpdateTransferLink();
    }
    void WatchTransfer(){
        var me=state.Devices.FirstOrDefault(x=>x.Local);
        if(transfer!=null && (state.Backend=="NeedsLogin" || state.Backend=="InUseOtherUser" ||
           (me!=null && me.UserId!=transfer.To.UserId))) ForgetTransfer();
        UpdateTransferLink();
    }
    void ReleaseDropView(){paintTransfer=null;dropArea=null;UpdateTransferLink();}
    static string Summary(DropBatch t) {
        if(t.Remaining==0)return "已发送 "+t.Succeeded+" 个文件";
        return "已发送 "+t.Succeeded+" 个，待重试 "+t.Remaining+" 个";
    }
    void UpdateTransferLink(){
        if(closed)return;
        var controls=Get<StackPanel>("TransferControls");
        bool view=transfer!=null && page==0 && selected==transfer.To.Id && dropArea!=null;
        bool show=transfer!=null && !view && (sending||transfer.Remaining>0);
        controls.Visibility=show?Visibility.Visible:Visibility.Collapsed;
        var link=Get<Button>("TransferLink");
        if(!show){link.ToolTip=null;return;}
        link.Content=sending?"发送中  "+Math.Min(transfer.AttemptSize,transfer.Attempted+1)+" / "+transfer.AttemptSize:"待重试 "+transfer.Remaining+" 个文件";
        link.ToolTip="查看发往 "+transfer.To.Name+" 的文件";
        var stop=Get<Button>("TransferStop");
        stop.Visibility=sending?Visibility.Visible:Visibility.Collapsed;
        stop.IsEnabled=transferStop!=null&&!transferStop.IsCancellationRequested;
    }
    void LocateTransfer(){
        if(transfer==null)return;
        var d=transfer.To;
        if(!state.Devices.Any(x=>DropBatch.SamePeer(d,x))){
            Message("暂时找不到原接收设备。请在它重新上线后刷新。");return;
        }
        Navigate(0);Get<TextBox>("SearchBox").Clear();
        selected=d.Id;RenderDevices();RevealDrop();
    }
    void RevealDrop(){
        var area=dropArea;
        if(area==null || page!=0)return;
        W.Dispatcher.BeginInvoke(DispatcherPriority.Loaded,new Action(()=>{
            if(!closed&&area==dropArea&&page==0)area.BringIntoView();
        }));
    }
    void UpdateTransfer(){
        if(closed)return;
        UpdateTransferLink();
        if(paintTransfer!=null)paintTransfer();
    }

    void AddTaildrop(StackPanel panel,Device device) {
        if(!device.Own || device.Tagged || device.Local)return;
        bool here=transfer!=null&&DropBatch.SamePeer(transfer.To,device);
        if(!device.Target&&device.Online&&!here)return;
        var area=new StackPanel{Name="TaildropSection"};
        area.Children.Add(Label("文件传输（Taildrop）"));
        if(here && sending){
            area.Children.Add(ProgressCard(transfer));
        }else{
            bool enabled=!busy&&!sending&&state.Running&&DropBatch.CanSend(device);
            var zone=FileDropArea(device,enabled);
            area.Children.Add(zone);
            if(here)area.Children.Add(TransferResult(device,transfer,enabled));
        }
        panel.Children.Add(area);dropArea=area;UpdateTransfer();
    }
    FrameworkElement ProgressCard(DropBatch batch){
        var box=new StackPanel{Name="TaildropProgress",VerticalAlignment=VerticalAlignment.Center};
        var counter=Text("",14,"Ink",true);
        var filename=One("",13,"Muted");filename.Margin=new Thickness(0,6,0,0);
        var stop=Btn("停止发送",StopTransfer);stop.Name="TaildropStop";
        stop.ToolTip="停止当前批次，已发送的文件会保留";
        var left=new StackPanel{VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,12,0)};
        left.Children.Add(counter);left.Children.Add(filename);
        box.Children.Add(Line(left,stop));
        var track=new Grid{Height=4,Margin=new Thickness(0,14,0,0)};
        var done=new ColumnDefinition();var rest=new ColumnDefinition();
        track.ColumnDefinitions.Add(done);track.ColumnDefinitions.Add(rest);
        var baseLine=new Border{CornerRadius=new CornerRadius(2),Background=C("Stroke")};
        Grid.SetColumnSpan(baseLine,2);track.Children.Add(baseLine);
        track.Children.Add(new Border{CornerRadius=new CornerRadius(2),Background=C("Accent")});
        box.Children.Add(track);
        var count=Text("",12,"Muted");count.Margin=new Thickness(0,9,0,0);box.Children.Add(count);
        paintTransfer=()=>{
            if(transfer!=batch)return;
            bool stopping=transferStop==null||transferStop.IsCancellationRequested;
            stop.IsEnabled=!stopping;
            int n=Math.Max(1,batch.AttemptSize);
            int index=Math.Min(n,batch.Attempted+1);
            counter.Text=stopping?"正在停止…":"正在发送  "+index+" / "+n;
            filename.Text=batch.Active==null?"正在准备…":batch.Active.ReceiveName;
            filename.ToolTip=filename.Text;
            count.Text="本批已发送 "+batch.Succeeded+" / "+batch.Files.Length+" 个文件";
            done.Width=new GridLength(batch.Attempted,GridUnitType.Star);
            rest.Width=new GridLength(n-batch.Attempted,GridUnitType.Star);
            AutomationProperties.SetName(box,counter.Text+"，"+filename.Text+"，"+count.Text);
        };
        var card=Frame(box,7);card.MinHeight=117;card.Padding=new Thickness(16,10,16,10);
        return card;
    }

    FrameworkElement TransferResult(Device device,DropBatch batch,bool enabled) {
        var block=new StackPanel{Name="TaildropResult",Margin=new Thickness(0,8,0,0)};
        var commands=new StackPanel{Orientation=Orientation.Horizontal};
        var list=new StackPanel();
        var summary=One(Summary(batch),13,batch.Remaining>0?"Ink":"Green");
        var toggle=Btn("",()=>{});
        var caret=Glyph("",11);caret.Margin=new Thickness(7,0,0,0);
        toggle.Content=Line(summary,caret);toggle.Padding=new Thickness(6,3,6,3);
        toggle.MinHeight=30;toggle.BorderThickness=new Thickness(0);
        toggle.Background=Brushes.Transparent;toggle.HorizontalContentAlignment=HorizontalAlignment.Left;
        toggle.Name="TaildropDetails";
        summary.ToolTip=summary.Text;
        if(batch.Remaining>0){
            var retry=Btn("重试",()=>StartTransfer(device,null,batch));retry.IsEnabled=enabled;
            retry.Name="TaildropRetry";retry.Padding=new Thickness(11,3,11,3);
            retry.MinHeight=30;retry.ToolTip="仅重试未发送成功的 "+batch.Remaining+" 个文件";
            AutomationProperties.SetName(retry,(string)retry.ToolTip);commands.Children.Add(retry);
        }
        var dismiss=Btn("",()=>{if(!sending&&batch==transfer){ForgetTransfer();RenderDevices();}});
        dismiss.Name="TaildropClear";dismiss.Width=30;dismiss.MinHeight=30;dismiss.Padding=new Thickness(0);
        dismiss.Content=Glyph("\uE711",11);dismiss.Background=Brushes.Transparent;dismiss.BorderThickness=new Thickness(0);
        dismiss.Margin=new Thickness(5,0,0,0);dismiss.ToolTip="清除本次传输记录";
        AutomationProperties.SetName(dismiss,(string)dismiss.ToolTip);commands.Children.Add(dismiss);
        block.Children.Add(Line(toggle,commands));
        if(!String.IsNullOrEmpty(batch.Stopped)) {
            var issue=Text(batch.Stopped,13,"Muted");issue.Margin=new Thickness(6,3,0,2);
            block.Children.Add(issue);
        }
        block.Children.Add(list);
        Action update=()=>{
            list.Children.Clear();
            caret.Text=detailsOpen?"\uE70E":"\uE70D";
            toggle.ToolTip=detailsOpen?"收起传输明细":"展开传输明细";
            AutomationProperties.SetName(toggle,summary.Text+"，"+toggle.ToolTip);
            if(detailsOpen)FillResults(batch,list);
        };
        toggle.Click+=(o,e)=>{detailsOpen=!detailsOpen;update();};
        update();
        return block;
    }
    void FillResults(DropBatch batch, StackPanel list) {
        const int perPage=5;
        var entries=batch.Files.OrderBy(x=>x.Step==DropStep.Sent).ToArray();
        int pages=(entries.Length+perPage-1)/perPage;
        detailPage=Math.Min(Math.Max(0,detailPage),pages-1);
        var rows=new StackPanel();
        foreach(var item in entries.Skip(detailPage*perPage).Take(perPage)){
            var name=One(item.ReceiveName,13);name.ToolTip=item.ReviewName;
            bool ok=item.Step==DropStep.Sent;
            var text=Text(ok?"已发送":item.Reason,12,ok?"Green":"Muted");
            var info=new StackPanel{Margin=new Thickness(0,0,8,0)};
            info.Children.Add(name);info.Children.Add(text);
            FrameworkElement right;
            if(String.IsNullOrEmpty(item.Original)){
                right=One(ReviewSize(item.Size),12,"Muted");
            }else{
                var issue=Btn("原因",()=>Fail("传输失败",item.Original));
                issue.ToolTip="查看中文释义和原始提示";
                issue.MinHeight=26;issue.FontSize=12;issue.Padding=new Thickness(8,2,8,2);
                right=issue;
            }
            var line=new Border{Child=Line(info,right),Padding=new Thickness(12,7,12,7),
                BorderBrush=C("Divider"),BorderThickness=new Thickness(0,rows.Children.Count==0?0:1,0,0)};
            rows.Children.Add(line);
        }
        var frame=Frame(rows,6);frame.Margin=new Thickness(0,6,0,0);list.Children.Add(frame);
        if(pages>1){
            var steps=new StackPanel{Orientation=Orientation.Horizontal};
            Action<int> go=n=>{detailPage=n;list.Children.Clear();FillResults(batch,list);};
            var back=Btn("上一页",()=>go(detailPage-1));var next=Btn("下一页",()=>go(detailPage+1));
            back.IsEnabled=detailPage>0;next.IsEnabled=detailPage<pages-1;
            foreach(var b in new[]{back,next}){
                b.FontSize=12;b.MinHeight=26;b.Padding=new Thickness(9,2,9,2);
                b.Margin=new Thickness(5,0,0,0);steps.Children.Add(b);
            }
            var pager=Line(Text((detailPage+1)+" / "+pages,12,"Muted"),steps);
            pager.Margin=new Thickness(6,6,0,0);list.Children.Add(pager);
        }
    }
}
}
