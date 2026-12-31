using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Globalization;
using System.Linq;
using System.Diagnostics;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;
using Draw=System.Drawing;

namespace TailnetCN {
internal sealed partial class Panel {
    internal readonly LocalTranslator local=new LocalTranslator();
    readonly Dictionary<string,Task<Notice>> notices=new Dictionary<string,Task<Notice>>();
    internal TextBox lookup;
    internal TextBlock lookupResult,lookupHead,localNote;
    internal StackPanel problems;
    Button fillCurrent,clearInput;
    CancellationTokenSource typing;
    int lookupSeq,alertRevision;
    const double ResultReserve=3*22;
    string[] displayedAlerts;
    string lastIcon;
    Draw.Icon trayIcon;
    internal static string TrayAsset(State s,bool light) {
        var choice=s.Backend=="Stopped"||s.Backend=="Checking"?"off":
            s.Backend=="NeedsLogin"||s.Backend=="NeedsMachineAuth"?"login":
            s.Alerts.Count>0||!s.Running?"warning":s.Devices.Any(x=>x.ActiveExit)?"exit":"on";
        return "tray-"+(light?"light-":"dark-")+choice+".ico";
    }
    internal static Draw.Icon LoadIcon(string resource,int size) {
        using(var file=Assembly.GetExecutingAssembly().GetManifestResourceStream(resource))
        using(var original=new Draw.Icon(file,size,size))return (Draw.Icon)original.Clone();
    }
    void ApplyIcon() {
        if(tray==null||closed)return;
        try{
            bool light=Convert.ToInt32(Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","SystemUsesLightTheme",1))!=0;
            string name=TrayAsset(state,light);
            tray.Text="Tailnet 中文 · "+state.Label;
            if(name==lastIcon)return;
            int dimension=System.Windows.Forms.SystemInformation.SmallIconSize.Width;
            var next=LoadIcon(name,dimension);
            var previous=trayIcon;tray.Icon=next;trayIcon=next;lastIcon=name;
            if(previous!=null)previous.Dispose();
        }catch{ /* Keep the application icon when the shell theme is unavailable. */ }
    }
    internal void WatchAlerts() {
        foreach(var old in notices.Keys.Where(x=>!state.Alerts.Contains(x)).ToArray())notices.Remove(old);
        foreach(string raw in state.Alerts.Distinct()) {
            if(notices.ContainsKey(raw))continue;
            var pending=local.Explain(raw);
            notices[raw]=pending;
            Announce(raw,pending);
        }
    }
    async void Announce(string raw,Task<Notice> pending) {
        try {
            var issue=await pending;
            Task<Notice> current;
            if(closed||localTest||page==2||!notices.TryGetValue(raw,out current)||current!=pending||!issue.Machine)return;
            string first=issue.Value.Split('\n')[0];
            Toast("离线机翻 · "+(first.Length>42?first.Substring(0,42)+"…":first)+"   ·   详见故障排查");
        }catch(OperationCanceledException){}catch{}
    }
    internal TextBlock Issue(string raw) {
        var text=Text("正在读取提示…"); text.Name="Issue";
        string safe=ZH.Clean(raw);
        text.ToolTip=safe;
        Task<Notice> answer;
        if(!notices.TryGetValue(safe,out answer))answer=local.Explain(safe);
        if(page==2&&!answer.IsCompleted&&safe.Length>0)text.Text="正在读取提示…\n\n\n原文\n"+safe;
        SetIssue(text,safe,answer,page==2?(int?)alertRevision:null);
        return text;
    }
    async void SetIssue(TextBlock control,string original,Task<Notice> pending,int? revision) {
        string display;
        try{display=(await pending).Display;}
        catch(OperationCanceledException){return;}
        catch{display=ZH.Translate(original)+"\n\n原文\n"+original;}
        if(closed||(revision.HasValue&&(page!=2||revision.Value!=alertRevision)))return;
        control.Text=display;
    }
    // The footprint is determined before the asynchronous result is known.
    // A user may expand long content. A short response never moves the next section.
    FrameworkElement ReadingArea(TextBlock text,double reserved) {
        var viewer=new ScrollViewer{
            Content=text,Style=(Style)W.FindResource("PaneScroll"),
            Height=reserved,Focusable=false,IsTabStop=false
        };
        var expand=Btn("",()=>{});
        expand.Name="ExpandText";
        expand.Width=28;expand.Height=28;expand.MinHeight=28;expand.Padding=new Thickness(0);
        expand.Background=Brushes.Transparent;expand.BorderThickness=new Thickness(0);
        expand.VerticalAlignment=VerticalAlignment.Top;expand.Visibility=Visibility.Hidden;
        bool opened=false;
        Action paint=()=>{
            bool needed=text.ActualHeight>reserved+.5;
            if(!needed)opened=false;
            viewer.Height=opened?Double.NaN:reserved;
            viewer.Focusable=viewer.IsTabStop=needed&&!opened;
            expand.Visibility=needed?Visibility.Visible:Visibility.Hidden;
            string name=opened?"收起全文":"展开全文";
            expand.ToolTip=name;
            System.Windows.Automation.AutomationProperties.SetName(expand,name);
            expand.Content=Glyph(opened?"\uE70E":"\uE70D",12);
        };
        viewer.PreviewMouseWheel+=(o,e)=>{
            bool up=e.Delta>0;
            if(!opened&&((up&&viewer.VerticalOffset>0)||(!up&&viewer.VerticalOffset<viewer.ScrollableHeight)))return;
            e.Handled=true;
            var parent=Get<ScrollViewer>("TroubleScroll");
            parent.RaiseEvent(new MouseWheelEventArgs(e.MouseDevice,e.Timestamp,e.Delta){RoutedEvent=Mouse.MouseWheelEvent,Source=parent});
        };
        text.SizeChanged+=(o,e)=>paint();
        expand.Click+=(o,e)=>{opened=!opened;viewer.ScrollToTop();paint();};
        var area=Line(viewer,expand);
        return area;
    }
    void AlertList(){
        if(problems==null)return;
        if(displayedAlerts!=null&&displayedAlerts.SequenceEqual(state.Alerts))return;
        displayedAlerts=state.Alerts.ToArray();
        alertRevision++;
        problems.Children.Clear();
        if(state.Alerts.Count==0)Card(problems,Text("未检测到问题",14,"Muted"));
        foreach(var e in state.Alerts){
            var message=Issue(e);
            // Reserve the attribution, translation, blank line, original label and original text.
            message.LineHeight=20;message.LineStackingStrategy=LineStackingStrategy.BlockLineHeight;
            message.VerticalAlignment=VerticalAlignment.Top;
            int lines=e.Length>145||e.Contains("\n")?8:5;
            Card(problems,ReadingArea(message,lines*20));
        }
        if(fillCurrent!=null)fillCurrent.IsEnabled=state.Alerts.Count>0;
    }
    void ClearLookup(){
        lookupSeq++;alertRevision++;displayedAlerts=null;
        if(typing!=null){typing.Cancel();typing.Dispose();typing=null;}
        if(lookup!=null){lookup.TextChanged-=LookupChanged;lookup.Clear();}
        if(lookupResult!=null)lookupResult.Text="";
        lookup=null;lookupHead=null;lookupResult=null;localNote=null;
        fillCurrent=null;clearInput=null;problems=null;
        Get<StackPanel>("TroubleBody").Children.Clear();
    }
    internal void OpenLookup() {
        if(page!=2)Navigate(2);
        if(lookup!=null){lookup.BringIntoView();lookup.Focus();Keyboard.Focus(lookup);}
    }
    void ShowOfflineStatus(bool failed=false) {
        localNote.Text=failed?"离线翻译暂不可用，仍可查询本机词库。":
            LocalTranslator.Ready?"英中离线翻译已启用":"未找到离线组件，仍可查询本机词库。";
        localNote.Foreground=C(failed||!LocalTranslator.Ready?"Accent":"Muted");
    }
    async void LookupChanged(object sender,TextChangedEventArgs args) {
        var box=lookup;
        if(closed||box==null||box!=sender)return;
        int current=++lookupSeq;
        if(typing!=null){typing.Cancel();typing.Dispose();typing=null;}
        var original=ZH.Clean(box.Text);
        clearInput.IsEnabled=box.Text.Length>0;
        lookupHead.Text="中文释义";
        ShowOfflineStatus();
        if(original.Length==0){lookupResult.MinHeight=ResultReserve;lookupResult.Text=ZH.Search("");return;}
        var scroll=lookupResult.Parent as ScrollViewer;
        if(scroll!=null)scroll.ScrollToTop();
        var cancel=typing=new CancellationTokenSource();
        var token=cancel.Token;
        lookupResult.Text="正在本机查询…";
        try{
            await Task.Delay(380,token);
            if(current!=lookupSeq||token.IsCancellationRequested||closed||page!=2)return;
            lookupResult.Text="正在本机翻译…";
            var answer=await local.Explain(original,true,token);
            if(current!=lookupSeq||token.IsCancellationRequested||closed||page!=2||box!=lookup)return;
            lookupHead.Text=answer.Heading;
            lookupResult.Text=answer.Value;
            ShowOfflineStatus(answer.Missing);
        }catch(OperationCanceledException){}
        catch{if(!closed&&current==lookupSeq&&box==lookup){
            lookupResult.Text=ZH.Search(original);ShowOfflineStatus(true);
        }}
    }
    internal void Trouble(){
        if(lookup!=null){AlertList();return;}
        var body=Get<StackPanel>("TroubleBody");
        var line=Line(Text("当前问题",16,"Ink",true),Btn("刷新",async()=>await Refresh(true)));
        line.Margin=new Thickness(0,0,0,9);body.Children.Add(line);
        problems=new StackPanel();body.Children.Add(problems);
        var shortcut=Text("Ctrl + /",12,"Muted");
        var title=Line(Text("翻译提示",14,"Ink",true),shortcut);title.Margin=new Thickness(0,23,0,8);
        body.Children.Add(title);
        lookup=new TextBox{AcceptsReturn=true,Height=84,MaxLength=4096,TextWrapping=TextWrapping.Wrap,Padding=new Thickness(11,9,11,9),
            Foreground=C("Ink"),Background=C("Search"),VerticalScrollBarVisibility=ScrollBarVisibility.Visible,VerticalContentAlignment=VerticalAlignment.Top,IsUndoEnabled=false};
        lookup.Name="Lookup";System.Windows.Automation.AutomationProperties.SetName(lookup,"原版提示");
        lookup.ToolTip="粘贴原版英文提示或输入关键词";
        lookup.TextChanged+=LookupChanged;
        DataObject.AddPastingHandler(lookup,(o,e)=>{
            if(!e.SourceDataObject.GetDataPresent(DataFormats.UnicodeText)) {e.CancelCommand();return;}
            string safe=ZH.Clean((string)e.SourceDataObject.GetData(DataFormats.UnicodeText));
            e.DataObject=new DataObject(DataFormats.UnicodeText,safe);
            e.FormatToApply=DataFormats.UnicodeText;
        });
        var inputFrame=Frame(lookup,5,"Search");body.Children.Add(inputFrame);
        var commands=new StackPanel{Orientation=Orientation.Horizontal};
        fillCurrent=Btn("当前问题",()=>lookup.Text=String.Join("\n",state.Alerts.Select(ZH.Clean)));
        clearInput=Btn("清空",()=>{lookup.Clear();lookup.Focus();});clearInput.Margin=new Thickness(8,0,0,0);clearInput.IsEnabled=false;
        commands.Children.Add(fillCurrent);commands.Children.Add(clearInput);
        localNote=Text("",12,"Muted");localNote.Margin=new Thickness(0,0,9,0);ShowOfflineStatus();
        var tools=Line(localNote,commands);tools.Margin=new Thickness(0,8,0,11);body.Children.Add(tools);
        lookupHead=Text("中文释义",14,"Ink",true);lookupHead.Margin=new Thickness(0,0,0,8);body.Children.Add(lookupHead);
        lookupResult=Text(ZH.Search(""));lookupResult.Name="Translation";lookupResult.LineHeight=22;
        lookupResult.MinHeight=ResultReserve;lookupResult.LineStackingStrategy=LineStackingStrategy.BlockLineHeight;
        lookupResult.VerticalAlignment=VerticalAlignment.Top;
        Card(body,ReadingArea(lookupResult,ResultReserve));
        body.Children.Add(Text("仅在本机处理，离开此页后清空输入。",12,"Muted"));
        body.Children.Add(Label("支持"));
        Card(body,Line(Text("联系 Tailscale 支持团队"),Btn("联系支持团队",()=>Go("https://tailscale.com/contact/support"))));
        AlertList();
    }
    internal async void Fail(string name,string raw) {
        if(closed||localTest)return;
        try{
            var issue=await local.Explain(raw);
            if(closed)return;
            if(issue.Display.Length<850){
                MessageBox.Show(W,issue.Display,name,MessageBoxButton.OK,MessageBoxImage.Warning);
            }else{
                var detail=new Window{Owner=W,Title=name,Width=570,Height=395,MinWidth=330,MinHeight=230,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=C("Main")};
                var body=new DockPanel{Margin=new Thickness(18)};
                var close=Btn("确定",()=>detail.Close());close.IsDefault=true;close.IsCancel=true;close.HorizontalAlignment=HorizontalAlignment.Right;
                close.Margin=new Thickness(0,14,0,0);DockPanel.SetDock(close,Dock.Bottom);body.Children.Add(close);
                body.Children.Add(new ScrollViewer{Content=Text(issue.Display),VerticalScrollBarVisibility=ScrollBarVisibility.Auto});
                detail.Content=body;detail.ShowDialog();
            }
        }catch(OperationCanceledException){}
        catch{if(!closed)Message("发生错误，请在故障排查中查看提示。\n"+ZH.Clean(raw));}
    }
}
}
