using System;
using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;

namespace TailnetCN {
internal sealed partial class Panel {
    static readonly string[] ReviewUnits={"字节","KB","MB","GB","TB","PB","EB","ZB","YB"};

    static string ReviewSize(decimal bytes) {
        int unit=0;
        while(bytes>=1024m&&unit<ReviewUnits.Length-1){bytes/=1024m;unit++;}
        return bytes.ToString("0.##",CultureInfo.InvariantCulture)+" "+ReviewUnits[unit];
    }

    sealed class ReviewEntry {
        public string Name { get; set; }
        public long Bytes { get; set; }
        public string Size { get {return ReviewSize(Bytes);} }
        public string Exact { get {return Bytes.ToString("N0",CultureInfo.InvariantCulture)+" 字节";} }
    }

    // Bind display names as literal text. Keep the scrolling viewport inside the
    // control template so the panel only realizes the rows in and near view.
    const string ReviewListMarkup=@"<ItemsControl xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation'
        VirtualizingPanel.IsVirtualizing='True' VirtualizingPanel.VirtualizationMode='Recycling'
        VirtualizingPanel.ScrollUnit='Pixel'>
      <ItemsControl.Template>
        <ControlTemplate TargetType='ItemsControl'>
          <ScrollViewer Style='{DynamicResource PaneScroll}' CanContentScroll='True'
              Focusable='True' IsTabStop='True' FocusVisualStyle='{DynamicResource KeyFocus}'
              AutomationProperties.Name='待发送文件清单'>
            <ItemsPresenter/>
          </ScrollViewer>
        </ControlTemplate>
      </ItemsControl.Template>
      <ItemsControl.ItemsPanel>
        <ItemsPanelTemplate><VirtualizingStackPanel/></ItemsPanelTemplate>
      </ItemsControl.ItemsPanel>
      <ItemsControl.ItemTemplate>
        <DataTemplate>
          <Border Padding='13,9,5,9' BorderThickness='0,0,0,1' BorderBrush='{DynamicResource Divider}'>
            <DockPanel>
              <TextBlock DockPanel.Dock='Right' Margin='14,0,0,0' Foreground='{DynamicResource Muted}'
                         Text='{Binding Size}' ToolTip='{Binding Exact}'/>
              <TextBlock Text='{Binding Name}' Foreground='{DynamicResource Ink}' TextWrapping='Wrap'/>
            </DockPanel>
          </Border>
        </DataTemplate>
      </ItemsControl.ItemTemplate>
    </ItemsControl>";

    internal Window CreateReview(Device device,string[] names,long[] sizes,bool retry) {
        // A valid batch can exceed Int64.MaxValue even though each file fits.
        decimal total=0;
        var entries=new ReviewEntry[names.Length];
        for(int i=0;i<entries.Length;i++){
            entries[i]=new ReviewEntry{Name=names[i],Bytes=sizes[i]};
            total+=sizes[i];
        }

        var work=SystemParameters.WorkArea;
        double width=Math.Max(300,Math.Min(536,work.Width-32));
        double height=Math.Max(270,Math.Min(232+40*Math.Min(9,names.Length),work.Height-32));
        var dialog=new Window{
            Title=retry?"确认重新发送文件":"确认发送文件",Icon=W.Icon,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,ShowInTaskbar=false,
            Width=width,Height=height,MinWidth=Math.Min(width,356),MinHeight=Math.Min(height,284),
            FontFamily=W.FontFamily,FontSize=W.FontSize,Language=W.Language,
            Background=C("Bar"),Foreground=C("Ink"),UseLayoutRounding=true,SnapsToDevicePixels=true
        };
        dialog.Resources.MergedDictionaries.Add(W.Resources);
        TextOptions.SetTextFormattingMode(dialog,TextOptions.GetTextFormattingMode(W));
        var bar=C("Bar") as SolidColorBrush;
        if(!localTest&&bar!=null&&!SystemParameters.HighContrast)
            dialog.SourceInitialized+=(o,e)=>Style(new WindowInteropHelper(dialog).Handle,20,bar.Color.R<128?1:0);

        var root=new DockPanel{Background=C("Bar")};
        dialog.Content=root;
        var cancel=Btn("取消",()=>dialog.DialogResult=false);
        var confirm=Btn(retry?"重新发送":"发送",()=>dialog.DialogResult=true);
        cancel.Name="TaildropCancel";cancel.IsCancel=true;
        confirm.Name="TaildropConfirm";confirm.IsDefault=false;
        NameScope.SetNameScope(dialog,new NameScope());
        dialog.RegisterName(cancel.Name,cancel);
        dialog.RegisterName(confirm.Name,confirm);
        confirm.BorderBrush=C("Accent");confirm.FontWeight=FontWeights.SemiBold;
        cancel.Margin=new Thickness(0,0,5,0);confirm.Margin=new Thickness(5,0,0,0);
        var actions=new UniformGrid{Columns=2,Rows=1,Margin=new Thickness(20,14,20,14)};
        actions.Children.Add(cancel);actions.Children.Add(confirm);
        DockPanel.SetDock(actions,Dock.Bottom);root.Children.Add(actions);

        var body=new DockPanel{Margin=new Thickness(20,16,20,14)};
        root.Children.Add(new Border{Child=body,Background=C("Main"),BorderBrush=C("Stroke"),BorderThickness=new Thickness(0,0,0,1)});
        var header=new StackPanel();
        DockPanel.SetDock(header,Dock.Top);body.Children.Add(header);
        var target=new DockPanel();
        var icon=Glyph(icons[0],22);icon.Foreground=C("Accent");icon.Margin=new Thickness(0,0,12,0);
        AutomationProperties.SetName(icon,"目标设备");
        target.Children.Add(icon);
        var identity=new StackPanel();
        var name=One("发送到 "+device.Name,18);name.FontWeight=FontWeights.SemiBold;
        name.ToolTip=new TextBlock{Text=device.Name,TextWrapping=TextWrapping.Wrap,MaxWidth=width-60};
        identity.Children.Add(name);
        identity.Children.Add(Text(String.IsNullOrEmpty(device.IP)?device.IP6:device.IP,13,"Muted"));
        target.Children.Add(identity);header.Children.Add(target);

        var count=Text((retry?"仅重试 ":"共 ")+names.Length+" 个文件",14,"Ink",true);
        var sum=One("合计 "+ReviewSize(total),14,"Muted");
        sum.ToolTip=total.ToString("N0",CultureInfo.InvariantCulture)+" 字节";
        sum.Margin=new Thickness(12,0,0,0);
        var summary=Line(count,sum);summary.Margin=new Thickness(0,16,0,8);
        header.Children.Add(summary);
        var list=(ItemsControl)XamlReader.Parse(ReviewListMarkup);
        list.ItemsSource=entries;
        body.Children.Add(Frame(list,7));

        dialog.Loaded+=(o,e)=>cancel.Focus();
        // A focused WPF Button also accepts Return when IsDefault is false.
        dialog.PreviewKeyDown+=(o,e)=>{
            if(e.Key==Key.Escape){e.Handled=true;dialog.DialogResult=false;return;}
            if(e.Key==Key.Return||e.SystemKey==Key.Return)e.Handled=true;
        };
        return dialog;
    }
}
}
