using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace TailnetCN {
internal sealed partial class Panel {
    FrameworkElement FileDropArea(Device device,bool enabled) {
        var area=new Grid{
            Name="TaildropArea",Background=Brushes.Transparent,IsEnabled=enabled,AllowDrop=enabled
        };
        var outline=new Rectangle{
            RadiusX=7,RadiusY=7,StrokeThickness=1,StrokeDashArray=new DoubleCollection{6,6},
            IsHitTestVisible=false
        };
        var content=new StackPanel{Margin=new Thickness(12,11,12,8),VerticalAlignment=VerticalAlignment.Center};
        area.Children.Add(outline);
        area.Children.Add(content);

        var arrow=new Path{
            Width=18,Height=20,HorizontalAlignment=HorizontalAlignment.Center,IsHitTestVisible=false,
            StrokeThickness=1.5,StrokeLineJoin=PenLineJoin.Round,
            StrokeStartLineCap=PenLineCap.Round,StrokeEndLineCap=PenLineCap.Round,
            Data=Geometry.Parse("M9,1 V12 M6,9 L9,12 12,9 "+
                "M6,5.5 H4.5 Q2,5.5 2,8 V16 Q2,18.5 4.5,18.5 "+
                "H13.5 Q16,18.5 16,16 V8 Q16,5.5 13.5,5.5 H12")
        };
        content.Children.Add(arrow);
        string prompt=enabled?"选择文件或将文件拖到这里，\n发送给这台设备…":
            !device.Online?"设备离线，暂时无法发送。":sending?"另一批文件正在发送。":"暂时无法发送，请稍后刷新。";
        var hint=Text(prompt,13,"Muted");
        hint.TextAlignment=TextAlignment.Center;
        hint.VerticalAlignment=VerticalAlignment.Center;
        hint.LineHeight=17;
        hint.MinHeight=34;
        hint.LineStackingStrategy=LineStackingStrategy.BlockLineHeight;
        hint.Margin=new Thickness(0,11,0,9);
        hint.IsHitTestVisible=false;
        content.Children.Add(hint);

        var choose=new Button{
            Name="TaildropChoose",Content="选择文件…",HorizontalAlignment=HorizontalAlignment.Center,
            MinWidth=86,MinHeight=24,Padding=new Thickness(12,2,12,2),FontSize=13,AllowDrop=enabled
        };
        choose.ToolTip="按住 Ctrl 或 Shift 可多选文件";
        AutomationProperties.SetName(choose,"选择文件");
        AutomationProperties.SetHelpText(choose,"可选择一个或多个文件发送给这台设备，也可将文件拖到这里。");
        choose.Click+=(o,e)=>{if(area.IsEnabled&&choose.IsEnabled)ChooseFiles(device);};
        content.Children.Add(choose);

        bool hot=false;
        Action paint=()=>{
            bool accent=hot||(area.IsEnabled&&area.IsKeyboardFocusWithin);
            outline.Stroke=C(accent?"Accent":"Muted");
            outline.Opacity=accent?1:.30;
            outline.Fill=hot?C("RowHover"):null;
            arrow.Stroke=C(hot?"Accent":"Muted");
            arrow.Opacity=hot?1:(area.IsEnabled ? .42 : .26);
            hint.Text=hot?"松开鼠标，\n核对待发送的文件…":prompt;
            hint.Opacity=hot?1:(area.IsEnabled ? .84 : .52);
        };
        area.IsKeyboardFocusWithinChanged+=(o,e)=>paint();
        paint();

        // Probe only the advertised format once per drag. Explorer supplies the paths on drop.
        IDataObject source=null;
        bool hasFiles=false;
        Func<DragEventArgs,bool> accepts=e=>{
            if(!area.IsEnabled||!area.AllowDrop||(e.AllowedEffects&DragDropEffects.Copy)==0||e.Data==null)return false;
            if(!Object.ReferenceEquals(source,e.Data)){
                source=e.Data;
                try{hasFiles=source.GetDataPresent(DataFormats.FileDrop,false);}
                catch(Exception){hasFiles=false;}
            }
            return hasFiles;
        };
        bool inside=false;
        Action clear=()=>{
            inside=false;
            source=null;
            hasFiles=false;
            hot=false;
            paint();
        };
        area.IsEnabledChanged+=(o,e)=>clear();
        area.Unloaded+=(o,e)=>clear();

        DragEventHandler hover=(o,e)=>{
            inside=true;
            e.Handled=true;
            bool accept=accepts(e);
            e.Effects=accept?DragDropEffects.Copy:DragDropEffects.None;
            if(hot!=accept){hot=accept;paint();}
        };
        area.DragEnter+=hover;
        area.DragOver+=hover;
        area.DragLeave+=(o,e)=>{
            e.Handled=true;
            inside=false;
            // Moving onto the button can raise Leave followed by Enter in the same dispatch.
            area.Dispatcher.BeginInvoke(DispatcherPriority.Input,new Action(()=>{if(!inside)clear();}));
        };
        area.Drop+=(o,e)=>{
            e.Handled=true;
            e.Effects=DragDropEffects.None;
            bool accept=accepts(e);
            clear();
            if(!accept)return;
            string[] paths;
            try{paths=e.Data.GetData(DataFormats.FileDrop,false) as string[];}
            catch(Exception){return;}
            if(paths==null||paths.Length==0||!area.IsEnabled||!area.AllowDrop)return;
            e.Effects=DragDropEffects.Copy;
            QueueFiles(device,paths);
        };
        return area;
    }
}
}
