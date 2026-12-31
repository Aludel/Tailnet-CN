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
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Shell;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms=System.Windows.Forms;
using Draw=System.Drawing;
using Dict=System.Collections.Generic.Dictionary<string,object>;
using Path=System.IO.Path;

[assembly:AssemblyTitle("Tailnet 中文")]
[assembly:AssemblyDescription("独立中文面板，通过本机 Tailscale 客户端连接")]
[assembly:AssemblyProduct("Tailnet 中文")]
[assembly:AssemblyVersion("1.4.0.0")]

namespace TailnetCN {
internal sealed class AboutVersions {
    internal static readonly string Panel = Assembly.GetExecutingAssembly().GetName().Version.ToString(3);
    internal readonly string Client;
    internal string Summary {
        get { return "Tailnet CN v" + Panel + (Client == null ? "" : "，Tailscale v" + Client); }
    }

    internal AboutVersions(string client) {
        // Keep arbitrary status text out of the clipboard, even on a malformed reply.
        if (client != null && System.Text.RegularExpressions.Regex.IsMatch(client, @"\A[0-9]{1,5}(\.[0-9]{1,5}){1,2}\z"))
            Client = client;
    }
}

internal sealed partial class Panel {
    internal readonly Window W;
    internal State state=new State{Backend="Checking"};
    internal string selected="";
    int page=0;
    bool small=false,busy=false,loading=false,sending=false,testing=false,closed=false,localTest=false;
    int toastId=0;
    bool switchingPage,refreshAgain;
    readonly Button[] navButtons=new Button[4];
    readonly TextBlock[] navLabels=new TextBlock[4];
    readonly Border[] navMarks=new Border[4];
    Border exitCard;
    TextBlock exitName;
    Forms.NotifyIcon tray;
    ContextMenu trayMenu;
    private DispatcherTimer timer;
    string currentPing="",pingId="";
    static readonly string[] titles={"设备","出口节点","故障排查","设置","账户设置"};
    static readonly string[] icons={"\uE975",null,"\uEBE8","\uE713","\uE77B"};
    T Get<T>(string name) where T:class {return (T)W.FindName(name);}
    Brush C(string name){return (Brush)W.Resources[name];}
    static Brush Paint(string hex){var brush=(SolidColorBrush)new BrushConverter().ConvertFromString(hex);brush.Freeze();return brush;}
    static bool Dark(){
        try{return Convert.ToInt32(Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","AppsUseLightTheme",1))==0;}catch{return false;}
    }
    void Palette(bool dark) {
        string[,] table={
          {"Bar","#1D2029","#F5F6FA"},{"Main","#242832","#F9FAFC"},{"Detail","#30333F","#FFFFFF"},
          {"Ink","#F8F9FC","#171920"},{"Muted","#D3D5DC","#53565F"},{"Stroke","#16FFFFFF","#14000000"},
          {"Button","#404249","#F4F4F5"},{"Hover","#484C59","#E6E9EF"},{"Search","#30343F","#FFFFFF"},
          {"RowHover","#0DFFFFFF","#09000000"},{"Pressed","#363A48","#DCDFE7"},{"Divider","#10FFFFFF","#10000000"},
          {"Active","#303441","#E8EBF0"},{"Chosen","#292D38","#E5E9EF"},{"Knob","#141414","#FFFFFF"},
          {"Accent","#F78161","#BF4326"},{"Green","#6CCB5F","#17883C"},{"Offline","#979AA3","#93959C"}
        };
        for(int i=0;i<table.GetLength(0);i++) W.Resources[table[i,0]]=Paint(table[i,dark?1:2]);
    }
    internal Panel(bool test=false,bool dark=true,ITaildrop interaction=null) {
        transferClient=test?interaction:new TaildropClient();
        localTest=test;
        W=(Window)XamlReader.Parse(ZH.Resource("Main.xaml"));
        Palette(test?dark:Dark());
        WindowChrome.SetWindowChrome(W,new WindowChrome{CaptionHeight=0,GlassFrameThickness=new Thickness(0),ResizeBorderThickness=new Thickness(5),UseAeroCaptionButtons=false,CornerRadius=new CornerRadius(7)});
        PolishWindow(test?dark:Dark());
        if(!test){
            W.Width=Math.Min(1010,Math.Max(840,SystemParameters.WorkArea.Width-32));
            W.Height=Math.Min(794,Math.Max(528,SystemParameters.WorkArea.Height-30));
        }
        using(var ico=Draw.Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location)){
            W.Icon=System.Windows.Interop.Imaging.CreateBitmapSourceFromHIcon(ico.Handle,Int32Rect.Empty,BitmapSizeOptions.FromEmptyOptions());
        }
        Get<Grid>("Header").MouseLeftButtonDown+=(o,e)=>{if(e.ClickCount==2)Max();else if(e.LeftButton==MouseButtonState.Pressed)W.DragMove();};
        Get<Button>("Minimize").Click+=(o,e)=>W.WindowState=WindowState.Minimized;
        Get<Button>("Maximize").Click+=(o,e)=>Max();
        Get<Button>("CloseWindow").Click+=(o,e)=>W.Close();
        Get<Button>("Account").Click+=(o,e)=>Navigate(4);
        BuildNav();
        Get<Button>("TransferLink").Click+=(o,e)=>LocateTransfer();
        Get<Button>("TransferStop").Click+=(o,e)=>StopTransfer();
        Get<Button>("Hamburger").Click+=(o,e)=>{small=!small;Nav();Size();};
        Get<Button>("Connection").Click+=async(o,e)=>await Switch();
        Get<Button>("ClearFind").Click+=(o,e)=>Get<TextBox>("SearchBox").Clear();
        Get<TextBox>("SearchBox").TextChanged+=(o,e)=>{
            Get<Button>("ClearFind").Visibility=Get<TextBox>("SearchBox").Text==""?Visibility.Collapsed:Visibility.Visible;
            if(page<=1&&!switchingPage)RenderDevices();
        };
        W.StateChanged+=(o,e)=>{
            bool max=W.WindowState==WindowState.Maximized;
            Get<Button>("Maximize").Content=max?"\uE923":"\uE922";Get<Button>("Maximize").ToolTip=max?"还原":"最大化";
            W.Padding=new Thickness(max?7:0);
        };
        W.PreviewKeyDown+=async(o,e)=>{
            if(Keyboard.Modifiers==ModifierKeys.Control&&(e.Key==Key.OemQuestion||e.Key==Key.Divide)){e.Handled=true;OpenLookup();return;}
            if(page>1&&Keyboard.Modifiers==ModifierKeys.None&&(e.Key==Key.PageDown||e.Key==Key.PageUp)&&navButtons.Any(b=>b.IsKeyboardFocused)){
                var view=Get<ScrollViewer>(page==2?"TroubleScroll":page==3?"SettingsScroll":"Extra");
                if(e.Key==Key.PageDown)view.PageDown();else view.PageUp();
                e.Handled=true;return;
            }
            if(e.Key==Key.F5){e.Handled=true;await Refresh(true);}
            if(e.Key==Key.Escape && page>1){e.Handled=true;Navigate(0);}
            if(Keyboard.Modifiers==ModifierKeys.Control&&e.Key==Key.F){e.Handled=true;if(page>1)Navigate(0);Get<TextBox>("SearchBox").Focus();}
        };
        W.SizeChanged+=(o,e)=>Size();
        W.Closing+=(o,e)=>{if(sending){e.Cancel=true;Message("正在传输文件。请等待传输完成，或先点“停止发送”再关闭面板。");}};
        W.Closed+=(o,e)=>{closed=true;ForgetTransfer();ForgetPhoto();ClearLookup();local.Dispose();notices.Clear();if(timer!=null)timer.Stop();if(tray!=null){tray.Visible=false;tray.Dispose();if(trayIcon!=null)trayIcon.Dispose();}if(trayMenu!=null)trayMenu.IsOpen=false;};
        if(!test){
            W.Loaded+=async(o,e)=>{BuildTray();await Refresh(true);};
            timer=new DispatcherTimer{Interval=TimeSpan.FromSeconds(25)};
            timer.Tick+=async(o,e)=>{if(!closed&&(W.IsVisible||tray!=null)&&!busy)await Refresh(false);};
            timer.Start();
        }
        Size();Render();
    }
    void Max(){W.WindowState=W.WindowState==WindowState.Maximized?WindowState.Normal:WindowState.Maximized;}
    internal void Size() {
        double width=W.ActualWidth>0?W.ActualWidth:W.Width;
        double left=small?50:width<947?175:220;
        Get<ColumnDefinition>("SideWidth").Width=new GridLength(left);
        Get<ColumnDefinition>("MiddleWidth").Width=new GridLength(Math.Max(226,Math.Min(315,(width-left)*0.40)));
    }
    TextBlock Text(string value,double size=14,string color="Ink",bool bold=false){
        return new TextBlock{Text=value,Foreground=C(color),FontSize=size,FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,VerticalAlignment=VerticalAlignment.Center,TextWrapping=TextWrapping.Wrap};
    }
    TextBlock One(string value,double size=14,string color="Ink"){
        var t=Text(value,size,color);t.TextTrimming=TextTrimming.CharacterEllipsis;t.TextWrapping=TextWrapping.NoWrap;return t;
    }
    TextBlock Glyph(string value,int size=14) {
        var t=Text(value,size);t.FontFamily=new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");return t;
    }
    Button Btn(string value,Action fn){
        var b=new Button{Content=value,VerticalAlignment=VerticalAlignment.Center};
        b.Click+=(o,e)=>fn();
        return b;
    }
    Border Frame(UIElement control,double radius=4,string color="Detail"){
        return new Border{Child=control,Background=C(color),CornerRadius=new CornerRadius(radius),BorderBrush=C("Stroke"),BorderThickness=new Thickness(1)};
    }
    Grid Line(UIElement first,UIElement last) {
        var g=new Grid();g.ColumnDefinitions.Add(new ColumnDefinition());
        g.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});
        g.Children.Add(first);Grid.SetColumn(last,1);g.Children.Add(last);
        return g;
    }
    Ellipse Dot(bool active){return new Ellipse{Width=9,Height=9,Fill=C(active?"Green":"Offline"),VerticalAlignment=VerticalAlignment.Center};}
    Border Accent(bool active,double height=16){
        return new Border{Width=3,Height=height,Background=active?C("Accent"):Brushes.Transparent,CornerRadius=new CornerRadius(2),VerticalAlignment=VerticalAlignment.Center};
    }
    TextBlock Label(string value){
        var title=Text(value,14,"Ink",true);title.Margin=new Thickness(0,30,0,8);return title;
    }
    void BuildNav(){
        var up=Get<StackPanel>("TopItems");var bottom=Get<StackPanel>("LowerItems");
        var card=new StackPanel();exitName=One("");card.Children.Add(exitName);card.Children.Add(Text("出口节点",12,"Muted"));
        var stop=Btn("Ⅱ",async()=>await Set("--exit-node=","停止使用此出口节点？"));stop.Width=34;stop.Padding=new Thickness(0);stop.Background=C("Accent");stop.Foreground=C("Knob");
        stop.Template=(ControlTemplate)W.Resources["ExitNodePause"];
        stop.ToolTip="停止使用此出口节点";System.Windows.Automation.AutomationProperties.SetName(stop,"停止使用此出口节点");
        exitCard=Frame(Line(card,stop),7,"Chosen");exitCard.Padding=new Thickness(12);exitCard.Margin=new Thickness(0,0,0,9);up.Children.Add(exitCard);
        for(int i=0;i<navButtons.Length;i++){
            int n=i;
            var bar=new StackPanel{Orientation=Orientation.Horizontal};
            navMarks[i]=Accent(false);bar.Children.Add(navMarks[i]);
            var icon=icons[i]!=null ? Glyph(icons[i],15) : (FrameworkElement)((DataTemplate)W.Resources["ExitNodeIcon"]).LoadContent();
            icon.Margin=new Thickness(9,0,14,0);bar.Children.Add(icon);
            navLabels[i]=One(titles[i]);bar.Children.Add(navLabels[i]);
            var item=navButtons[i]=Btn("",()=>Navigate(n));item.Content=bar;item.Height=36;item.Padding=new Thickness(0);
            item.BorderThickness=new Thickness(0);item.Margin=new Thickness(0,0,0,4);
            item.HorizontalContentAlignment=HorizontalAlignment.Left;item.ToolTip=titles[n];
            System.Windows.Automation.AutomationProperties.SetName(item,titles[n]);
            (i<2?up:bottom).Children.Add(item);
        }
    }
    void Nav(){
        var device=state.Devices.FirstOrDefault(x=>x.ActiveExit);
        exitName.Text=device==null?"":device.Name;
        exitCard.Visibility=device!=null&&!small?Visibility.Visible:Visibility.Collapsed;
        navLabels[2].Text=titles[2]+(state.Alerts.Count>0?"  ("+state.Alerts.Count+")":"");
        for(int i=0;i<navButtons.Length;i++){
            bool active=page==i||(i==3&&page==4);
            navLabels[i].Visibility=small?Visibility.Collapsed:Visibility.Visible;
            navMarks[i].Background=active?C("Accent"):Brushes.Transparent;
            navButtons[i].Background=active?C("Chosen"):Brushes.Transparent;
        }
    }
    internal void Navigate(int n) {
        if(closed||page==n)return;
        bool focusPage=Get<Grid>("Browser").IsKeyboardFocusWithin||Get<ScrollViewer>("TroubleScroll").IsKeyboardFocusWithin||
            Get<ScrollViewer>("SettingsScroll").IsKeyboardFocusWithin||Get<ScrollViewer>("Extra").IsKeyboardFocusWithin;
        if(page==2)ClearLookup();
        if(page<2&&n>=2)ReleaseDropView();
        if(page==3){InvalidateSettings(false);restorePrefFocus=null;}
        if(page==4)Get<StackPanel>("ExtraBody").Children.Clear();
        page=n;selected="";
        switchingPage=true;
        try{Get<TextBox>("SearchBox").Clear();}finally{switchingPage=false;}
        if(n<2)Get<ScrollViewer>("DetailsScroll").ScrollToTop();
        Render();
        var target=n==4?3:n;
        if(focusPage)navButtons[target].Focus();
        if(!localTest&&W.IsVisible&&SystemParameters.ClientAreaAnimation&&!SystemParameters.HighContrast){
            var duration=new Duration(TimeSpan.FromMilliseconds(100));
            navMarks[target].BeginAnimation(UIElement.OpacityProperty,new DoubleAnimation(.35,1,duration){FillBehavior=FillBehavior.Stop});
            Get<TextBlock>("Heading").BeginAnimation(UIElement.OpacityProperty,new DoubleAnimation(.82,1,duration){FillBehavior=FillBehavior.Stop});
        }
    }
    internal void Render(){
        WatchTransfer();WatchAlerts();ApplyIcon();
        if(page!=4)accountFace=null;
        string user=state.Login!=""?state.Login:"Tailscale";
        Get<TextBlock>("User").Text=user;Get<TextBlock>("Status").Text=state.Label;
        ProfileChanged();
        Get<Border>("Track").Background=state.Running?C("Accent"):C("Offline");
        Get<Ellipse>("Knob").HorizontalAlignment=state.Running?HorizontalAlignment.Right:HorizontalAlignment.Left;
        Get<Button>("Connection").IsEnabled=!busy&&!sending&&(state.Running||state.Backend=="Stopped");
        Get<TextBlock>("Heading").Text=titles[page];
        Nav();
        if(page<2)RenderDevices();
        else if(page==2)Trouble();
        else if(page==3)Settings();
        else Accounts();
        Get<Grid>("Browser").Visibility=page<2?Visibility.Visible:Visibility.Collapsed;
        Get<ScrollViewer>("TroubleScroll").Visibility=page==2?Visibility.Visible:Visibility.Collapsed;
        Get<ScrollViewer>("SettingsScroll").Visibility=page==3?Visibility.Visible:Visibility.Collapsed;
        Get<ScrollViewer>("Extra").Visibility=page==4?Visibility.Visible:Visibility.Collapsed;
    }
    bool Match(Device d,string q){return (d.Name+" "+d.OS+" "+d.Domain+" "+d.IP+" "+d.IP6).IndexOf(q,StringComparison.OrdinalIgnoreCase)>=0;}
    void Group(string name,IEnumerable<Device> devices,StackPanel list) {
        if(!devices.Any())return;
        var title=Text(name,20);title.Margin=new Thickness(8,25,0,14);list.Children.Add(title);
        foreach(var device in devices) {
            Device d=device;
            bool picked=d.Id==selected;
            var btn=Btn("",()=>{selected=d.Id;Get<ScrollViewer>("DetailsScroll").ScrollToTop();RenderDevices();});
            var grid=new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(3)});
            grid.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(25)});
            grid.ColumnDefinitions.Add(new ColumnDefinition());
            grid.Children.Add(Accent(picked));
            var dot=Dot(d.Online);dot.VerticalAlignment=VerticalAlignment.Top;dot.Margin=new Thickness(0,10,0,0);Grid.SetColumn(dot,1);grid.Children.Add(dot);
            var info=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
            info.Children.Add(One(d.Name));info.Children.Add(One(d.IP!=""?d.IP:d.IP6,12,"Muted"));Grid.SetColumn(info,2);grid.Children.Add(info);
            btn.BorderThickness=new Thickness(0);btn.HorizontalContentAlignment=HorizontalAlignment.Stretch;btn.Padding=new Thickness(0,0,6,0);
            btn.Background=picked?C("Active"):Brushes.Transparent;
            btn.Content=grid;btn.Height=49;btn.Margin=new Thickness(0,0,0,5);btn.ToolTip=d.Name+" · "+(d.Online?"在线":"离线");
            System.Windows.Automation.AutomationProperties.SetName(btn,d.Name+"，"+(d.Online?"已连接":"离线"));list.Children.Add(btn);
        }
    }

    void RenderDevices() {
        var list=Get<StackPanel>("Groups");list.Children.Clear();
        var panel=Get<StackPanel>("Details");panel.Children.Clear();
        ReleaseDropView();
        string search=Get<TextBox>("SearchBox").Text.Trim();
        var filtered=state.Devices.Where(d=>Match(d,search)&&(page==0||(!d.Local&&(d.Offers||d.ActiveExit)))).ToList();
        var self=filtered.FirstOrDefault(d=>d.Id==selected)??filtered.FirstOrDefault();
        if(self==null){
            var no=Text(search!=""?"未找到结果":page==1?"没有可用的出口节点":state.Backend=="Checking"?"正在读取设备…":"未找到设备",15,"Muted");
            no.Margin=new Thickness(8,24,8,14);list.Children.Add(no);
            if(page==1){
                var learn=Btn("了解如何配置出口节点",()=>Go("https://tailscale.com/docs/features/exit-nodes#configure-an-exit-node"));learn.Margin=new Thickness(8,0,8,5);list.Children.Add(learn);
            }
            if(state.Alerts.Count>0){
                foreach(string a in state.Alerts){panel.Children.Add(Label("连接提示"));panel.Children.Add(Issue(a));}
                var btn=Btn("故障排查",()=>Navigate(2));btn.Margin=new Thickness(0,15,0,0);panel.Children.Add(btn);
            }
            if(state.Backend!="Checking" && search=="" && page==0){
                var retry=Btn("刷新",async()=>await Refresh(true));retry.Margin=new Thickness(8,8,8,0);list.Children.Add(retry);
                var open=Btn("打开原版 Tailscale",Official);open.Margin=new Thickness(8,8,8,0);list.Children.Add(open);
            }
            return;
        }
        if(!filtered.Any(d=>d.Id==selected)) selected=self.Id;
        if(page==0){
            Group("本机",filtered.Where(d=>d.Local),list);
            Group("你的设备",filtered.Where(d=>!d.Local&&!d.Tagged&&d.Own),list);
            Group("已标记的设备",filtered.Where(d=>!d.Local&&d.Tagged),list);
            Group("其他用户",filtered.Where(d=>!d.Local&&!d.Tagged&&!d.Own),list);
        } else Group("可用的出口节点",filtered,list);
        var name=Text(self.Name,20);
        panel.Children.Add(name);
        var connection=new StackPanel{Orientation=Orientation.Horizontal,Margin=new Thickness(0,17,0,0)};
        connection.Children.Add(Dot(self.Online));var status=Text(self.Online?"已连接":"离线");status.Margin=new Thickness(9,0,0,0);connection.Children.Add(status);
        panel.Children.Add(connection);
        if(page==1){
            var toggle=Btn(self.ActiveExit?"停止使用出口节点":"使用此出口节点",async()=>await Set("--exit-node="+(self.ActiveExit?"":self.IP),self.ActiveExit?"停止使用此出口节点？":"使用“"+self.Name+"”作为出口节点？"));
            toggle.IsEnabled=self.ActiveExit||self.Usable;
            toggle.Margin=new Thickness(0,18,0,0);panel.Children.Add(toggle);
        }
        panel.Children.Add(Label("Tailscale 地址"));
        var addresses=new StackPanel();
        AddAddress(addresses,self.Domain,"MagicDNS 主机名");
        AddAddress(addresses,self.IP,"IPv4");
        AddAddress(addresses,self.IP6,"IPv6");
        panel.Children.Add(Frame(addresses));
        if(!self.Local && page==0){
            AddTaildrop(panel,self);
            panel.Children.Add(Label("网络测试（Ping）"));
            var button=Btn(testing?"正在测试…":"测试设备",async()=>await Ping(self));
            button.IsEnabled=!testing&&self.Usable;
            var message=Text(!self.Online?"设备已离线":pingId==self.Id&&currentPing.Length>0?currentPing:"测试连接稳定性",13,"Muted");message.Margin=new Thickness(0,0,8,0);
            var box=Frame(Line(message,button));box.Padding=new Thickness(13);panel.Children.Add(box);
        }
        panel.Children.Add(Label("详细信息"));
        var rows=new StackPanel();
        if(!self.Local)InfoRow(rows,"操作系统",self.OS);
        InfoRow(rows,"密钥到期时间",self.Expires);
        panel.Children.Add(Frame(rows));
    }
    void AddAddress(StackPanel group,string value,string title){
        if(value=="")return;
        var left=new StackPanel{VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,9,0)};
        var address=Text(value);address.ToolTip=value;
        left.Children.Add(address);left.Children.Add(Text(title,12,"Muted"));
        var copy=Btn("复制",()=>Copy(value));copy.MinWidth=W.Width<940?76:120;copy.ToolTip="复制 "+title;
        System.Windows.Automation.AutomationProperties.SetName(copy,"复制 "+title);
        var row=new Border{Child=Line(left,copy),MinHeight=68,Padding=new Thickness(16,7,14,7),BorderBrush=C("Stroke"),BorderThickness=new Thickness(0,group.Children.Count>0?1:0,0,0)};
        group.Children.Add(row);
    }
    void InfoRow(StackPanel group,string name,string value){
        var row=new Border{Child=Line(Text(name),Text(value,14,"Muted")),MinHeight=52,Padding=new Thickness(16,7,16,7),BorderBrush=C("Stroke"),BorderThickness=new Thickness(0,group.Children.Count>0?1:0,0,0)};
        group.Children.Add(row);
    }
    void Card(StackPanel stack,UIElement inner){
        var b=Frame(inner,5);b.Padding=new Thickness(15,12,15,12);b.Margin=new Thickness(0,0,0,6);stack.Children.Add(b);
    }
    readonly CheckBox[] prefRows=new CheckBox[6];
    readonly SemaphoreSlim prefGate=new SemaphoreSlim(1,1);
    TextBlock prefNote,settingsVersion;
    AboutVersions aboutVersions;
    CheckBox restorePrefFocus;
    bool?[] preferences;
    int prefRevision;
    bool needPrefs=true,prefLoading;

    void Toggle(StackPanel options,string label,string flag,string description=""){
        int index=options.Children.Count;
        var copy=new StackPanel();
        copy.Children.Add(Text(label));
        if(description.Length>0){
            var sub=Text(description,12,"Muted");sub.Margin=new Thickness(0,2,0,0);copy.Children.Add(sub);
        }
        var field=new CheckBox{Content=copy,Style=(Style)W.Resources["PreferenceRow"],IsChecked=null,IsEnabled=false};
        prefRows[index]=field;
        System.Windows.Automation.AutomationProperties.SetName(field,label);
        System.Windows.Automation.AutomationProperties.SetHelpText(field,description);
        field.Click+=async(o,e)=>{
            bool next=field.IsChecked==true;
            field.IsChecked=preferences==null?null:preferences[index];
            if(!field.IsEnabled||!field.IsChecked.HasValue||prefLoading||needPrefs)return;
            bool value=flag=="shields-up"?!next:next;
            await Set("--"+flag+"="+(value?"true":"false"),(next?"开启":"关闭")+"“"+label+"”？");
        };
        options.Children.Add(new Border{Child=field,BorderBrush=C("Divider"),BorderThickness=new Thickness(0,index==0?0:1,0,0)});
    }
    void BuildSettings(){
        var body=Get<StackPanel>("SettingsBody");
        Card(body,Line(Text("账户"),Btn("账户设置",()=>Navigate(4))));
        prefNote=One("",12,"Muted");
        var heading=Line(Text("应用偏好设置",14,"Ink",true),prefNote);
        heading.MinHeight=20;heading.Margin=new Thickness(0,30,0,8);body.Children.Add(heading);
        var opts=new StackPanel();
        Toggle(opts,"允许传入连接","shields-up");
        Toggle(opts,"使用 Tailscale DNS 设置","accept-dns","DNS 查询遵循网络的统一 DNS 设置。");
        Toggle(opts,"使用子网路由器","accept-routes","按网络规则路由流量。部分网络需要开启此项才能访问不以 100.x.y.z 开头的地址。");
        Toggle(opts,"无人值守运行","unattended","即使没有用户登录，也让 Tailscale 保持运行。");
        Toggle(opts,"将此设备用作出口节点","advertise-exit-node","其他设备可选择通过它转发流量。启用后需要管理员在管理控制台中批准。");
        Toggle(opts,"允许访问本地网络","exit-node-allow-lan-access");
        body.Children.Add(Frame(opts,5));
        body.Children.Add(Label("关于"));
        var versions=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
        versions.Children.Add(One("Tailnet CN 面板  "+AboutVersions.Panel));
        settingsVersion=One("",13,"Muted");
        settingsVersion.Margin=new Thickness(0,4,0,0);
        versions.Children.Add(settingsVersion);
        var actions=new StackPanel{Orientation=Orientation.Horizontal};
        var copy=Btn("复制版本信息",()=>Copy(aboutVersions.Summary));
        copy.ToolTip="只复制已读取到的面板和客户端版本号";
        copy.Margin=new Thickness(8,0,8,0);
        actions.Children.Add(copy);
        actions.Children.Add(Btn("打开原版",Official));
        Card(body,Line(versions,actions));
        body.Children.Add(Text("Tailnet 中文是独立面板，网络连接由本机 Tailscale 客户端管理。",12,"Muted"));
    }
    static bool?[] ReadPreferences(){
        // Do not carry a CLI reply, its parsed dictionary or its errors into the UI task.
        var reply=TS.Run("debug prefs");
        if(reply.Code!=0)return null;
        var d=TS.Decode(reply.Text);
        if(d==null)return null;
        var routes=TS.Field(d,"AdvertiseRoutes");
        return new bool?[]{
            !(TS.Field(d,"ShieldsUp") as bool?),
            TS.Field(d,"CorpDNS") as bool?,
            TS.Field(d,"RouteAll") as bool?,
            TS.Field(d,"ForceDaemon") as bool?,
            d.ContainsKey("AdvertiseRoutes")&&(routes==null||routes is object[])?
                (bool?)TS.Items(d,"AdvertiseRoutes").Contains("0.0.0.0/0"):null,
            TS.Field(d,"ExitNodeAllowLANAccess") as bool?
        };
    }
    void PaintPreferences(){
        bool waiting=needPrefs||prefLoading;
        bool failed=!waiting&&preferences==null;
        prefNote.Text=waiting?(preferences==null?"正在获取设置…":""):
            failed?"获取设置失败，按 F5 重试":preferences.Any(value=>!value.HasValue)?"部分设置不可用":"";
        prefNote.Foreground=C(failed?"Accent":"Muted");
        for(int i=0;i<prefRows.Length;i++){
            var row=prefRows[i];
            row.IsChecked=preferences==null?null:preferences[i];
            row.IsEnabled=!waiting&&row.IsChecked.HasValue&&state.Running&&!busy&&!sending&&!localTest;
        }
        if(!waiting&&restorePrefFocus!=null){
            var target=restorePrefFocus;restorePrefFocus=null;
            if(W.IsActive&&target.IsEnabled&&(Keyboard.FocusedElement==null||Keyboard.FocusedElement==W))target.Focus();
        }
    }
    void InvalidateSettings(bool forget){
        prefRevision++;
        needPrefs=true;prefLoading=false;
        if(forget){preferences=null;restorePrefFocus=null;}
        else if(page==3){
            var focused=Keyboard.FocusedElement as CheckBox;
            if(focused!=null&&prefRows.Contains(focused))restorePrefFocus=focused;
        }
        if(prefNote!=null)PaintPreferences();
    }
    async void Settings(){
        aboutVersions=new AboutVersions(state.Version);
        if(prefNote==null)BuildSettings();
        settingsVersion.Text="Windows 版 Tailscale  "+(aboutVersions.Client??(state.Backend=="Checking"?"正在读取…":"未读取到"));
        if(!needPrefs||busy||localTest){PaintPreferences();return;}
        await LoadPreferences(0,null);
    }
    bool CurrentSettings(int revision){
        return !closed&&page==3&&revision==prefRevision;
    }
    async Task LoadPreferences(int delayMs,bool?[] simulated){
        int revision=++prefRevision;
        needPrefs=false;prefLoading=true;
        PaintPreferences();
        bool?[] values=null;
        try{
            if(localTest){
                await Task.Delay(delayMs);
                values=simulated;
            }else{
                // Only the most recent visit may start another CLI read after a slow one.
                await prefGate.WaitAsync();
                try{
                    if(!CurrentSettings(revision))return;
                    values=await Task.Run(()=>ReadPreferences());
                }finally{prefGate.Release();}
            }
        }catch(Exception){values=null;}
        if(!CurrentSettings(revision))return;
        preferences=values!=null&&values.Any(value=>value.HasValue)?values:null;
        prefLoading=false;
        PaintPreferences();
    }
    // Test-only switch values in display order. Omit all for failure, use null for an unavailable row.
    internal Task SimulateSettingsAsync(int delayMs,params bool?[] values){
        if(!localTest||closed||page!=3)throw new InvalidOperationException();
        if(delayMs<0||values==null||(values.Length!=0&&values.Length!=prefRows.Length))throw new ArgumentException();
        return LoadPreferences(delayMs,values.Length==0?null:(bool?[])values.Clone());
    }
    void Accounts(){
        var body=Get<StackPanel>("ExtraBody");body.Children.Clear();
        var account=new StackPanel{VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,12,0)};
        var fullName=One(String.IsNullOrWhiteSpace(state.Account)?"Tailscale":state.Account,17);
        var login=One(state.Login,13,"Muted");login.Margin=new Thickness(0,3,0,0);
        account.Children.Add(fullName);account.Children.Add(login);
        var avatar=AccountFace();
        var identity=new Grid();
        identity.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});identity.ColumnDefinitions.Add(new ColumnDefinition());
        identity.Children.Add(avatar);Grid.SetColumn(account,1);identity.Children.Add(account);
        Card(body,Line(identity,Btn("在原版中管理",Official)));
        Card(body,Line(Text("管理控制台"),Btn("打开",()=>Go("https://login.tailscale.com/admin/machines"))));
        var local=state.Devices.FirstOrDefault(d=>d.Local);
        if(local!=null){
            body.Children.Add(Label("当前配置"));
            var details=new StackPanel();
            InfoRow(details,"本机",local.Name);InfoRow(details,"状态",state.Label);InfoRow(details,"密钥到期时间",local.Expires);body.Children.Add(Frame(details));
        }
    }

    void Message(string value){if(!closed&&!localTest)MessageBox.Show(W,value,"Tailnet 中文",MessageBoxButton.OK,MessageBoxImage.Information);}
    bool Confirm(string question,string detail) {
        return !closed&&!localTest && MessageBox.Show(W,question+"\n\n"+detail,"请确认",MessageBoxButton.YesNo,MessageBoxImage.Warning,MessageBoxResult.No)==MessageBoxResult.Yes;
    }
    async void Toast(string text) {
        if(closed)return;
        int previous=++toastId;
        var b=Get<Border>("Toast");Get<TextBlock>("ToastMessage").Text=text;b.Visibility=Visibility.Visible;
        await Task.Delay(2600);
        if(previous==toastId)b.Visibility=Visibility.Collapsed;
    }
    void Copy(string value){try{Clipboard.SetText(value);Toast("已复制到剪贴板");}catch{Message("暂时无法写入剪贴板，请重试。");}}
    void Go(string address){try{Process.Start(new ProcessStartInfo(address){UseShellExecute=true});}catch{Message("无法打开页面，请检查默认浏览器设置。");}}
    void Official(){
        try {
            var app=Path.Combine(TS.Folder,"tailscale-ipn.exe");
            if(!File.Exists(app))throw new FileNotFoundException();
            Process.Start(new ProcessStartInfo(app){WorkingDirectory=TS.Folder,UseShellExecute=false});
            Toast("可从任务栏通知区域打开 Tailscale。");
        }catch{Message("无法打开官方客户端，请确认 Tailscale 已安装。");}
    }
    async Task Refresh(bool force){
        if(closed||localTest||busy)return;
        if(force&&page==3)InvalidateSettings(false);
        if(loading){if(force)refreshAgain=true;return;}
        loading=true;
        try{
            do{
                refreshAgain=false;
                var fresh=await Task.Run(()=>TS.Status());
                if(closed||busy)return;
                if(refreshAgain){force=true;continue;}
                var before=state.Devices.FirstOrDefault(x=>x.Local);
                var after=fresh.Devices.FirstOrDefault(x=>x.Local);
                bool contextChanged=state.Backend!=fresh.Backend||state.Login!=fresh.Login||state.Account!=fresh.Account||
                    state.Version!=fresh.Version||(before==null?"":before.Id)!=(after==null?"":after.Id);
                bool changed=contextChanged||state.PictureURL!=fresh.PictureURL||!state.Alerts.SequenceEqual(fresh.Alerts);
                state=fresh;
                if(contextChanged)InvalidateSettings(true);
                if(force||page<2||changed)Render();
                else{Nav();ApplyIcon();ProfileChanged();}
            }while(refreshAgain);
        }finally{loading=false;}
    }
    async Task Ping(Device d) {
        if(testing||!d.Usable||localTest)return;
        testing=true;pingId=d.Id;currentPing="正在测试…";RenderDevices();
        try {
            string issue=null;
            string result=await Task.Run(()=>TS.Ping(d,out issue));
            currentPing=issue==null?result:(await local.Explain(issue)).Display;
        }catch(OperationCanceledException){}
        finally{testing=false;if(page==0&&!closed)RenderDevices();}
    }
    async Task Change(string arguments){
        if(sending||busy||localTest)return;busy=true;Get<Button>("Connection").IsEnabled=false;
        InvalidateSettings(false);
        try{
            var result=await Task.Run(()=>TS.Run(arguments,18000));
            if(result.Code!=0)Fail("操作未完成",result.Why("Failed to apply setting"));
        }finally{busy=false;}
        if(!closed){await Refresh(true);Get<Button>("Connection").IsEnabled=!sending&&(state.Running||state.Backend=="Stopped");}
    }
    async Task Switch(){
        if(!state.Running&&state.Backend!="Stopped")return;
        if(state.Running&&!Confirm("确定要断开 Tailscale 连接吗？","断开后，Mac 上的 SSH 和 Orca 远程连接也会中断。只想关闭中文面板时，请点击右上角的关闭按钮。"))return;
        await Change(state.Running?"down":"up");
    }
    async Task Set(string flag,string label){
        if(!state.Running||busy||sending)return;
        if(!Confirm(label,"这会更改本机的 Tailscale 设置，可能影响联网或中断远程连接。"))return;
        await Change("set "+flag);
    }
    void Show(){
        if(closed)return;W.Show();if(W.WindowState==WindowState.Minimized)W.WindowState=WindowState.Normal;W.Activate();
    }
    void BuildTray(){
        try {
            trayIcon=Draw.Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location);
            tray=new Forms.NotifyIcon{Text="Tailnet 中文",Icon=trayIcon};
            ApplyIcon();
            trayMenu=new ContextMenu();
            Func<string,Action,MenuItem> item=(name,run)=>{var menuItem=new MenuItem{Header=name};menuItem.Click+=(o,e)=>run();return menuItem;};
            tray.MouseClick+=(o,e)=>{
                if(e.Button==Forms.MouseButtons.Left){Show();return;}
                if(e.Button!=Forms.MouseButtons.Right)return;
                ApplyIcon();trayMenu.Items.Clear();
                trayMenu.Items.Add(item(state.Label,()=>Show()));
                var local=state.Devices.FirstOrDefault(x=>x.Local);
                if(local!=null)trayMenu.Items.Add(item("本机  "+local.IP,()=>Copy(local.IP)));
                trayMenu.Items.Add(new Separator());
                trayMenu.Items.Add(item("设备",()=>{Show();Navigate(0);}));
                trayMenu.Items.Add(item("出口节点",()=>{Show();Navigate(1);}));
                trayMenu.Items.Add(item("故障排查",()=>{Show();Navigate(2);}));
                trayMenu.Items.Add(item("设置",()=>{Show();Navigate(3);}));
                trayMenu.Items.Add(new Separator());
                trayMenu.Items.Add(item("退出中文面板（保持 VPN 状态）",()=>W.Close()));
                trayMenu.Placement=System.Windows.Controls.Primitives.PlacementMode.MousePoint;
                trayMenu.IsOpen=true;
            };
            tray.Visible=true;
        }catch{Toast("通知区域图标暂不可用，仍可使用主窗口。");}
    }

}
internal static class Program {
    [STAThread]
    public static int Main(string[] argv) {
        bool offline=argv.Length>0&&argv[0]=="--offline-check";
        try {
            var app=new Application{ShutdownMode=ShutdownMode.OnMainWindowClose};
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(app.Dispatcher));
            if(offline) {
                int code=LocalTranslator.Check();
                app.Shutdown();return code;
            }
            var panel=new Panel();
            app.DispatcherUnhandledException+=(o,e)=>{
                e.Handled=true;
                panel.Fail("执行操作时遇到问题",e.Exception.Message);
            };
            app.Run(panel.W);return 0;
        }catch(Exception){
            if(offline)return 22;
            MessageBox.Show("无法打开中文面板。请确认系统已安装 .NET Framework 4.8。","Tailnet 中文",MessageBoxButton.OK,MessageBoxImage.Error);
            return 1;
        }
    }
}
}
