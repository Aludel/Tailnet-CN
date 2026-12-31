using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shell;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using Microsoft.Win32;

[assembly:TargetFramework(".NETFramework,Version=v4.8",FrameworkDisplayName=".NET Framework 4.8")]
namespace TailnetCN {
internal sealed partial class Panel {
    [DllImport("dwmapi.dll",PreserveSig=true)]
    static extern int DwmSetWindowAttribute(IntPtr hwnd,int attribute,ref int value,int size);
    [DllImport("dwmapi.dll",PreserveSig=true)]
    static extern int DwmIsCompositionEnabled([MarshalAs(UnmanagedType.Bool)]out bool active);
    static bool Style(IntPtr handle,int attribute,int value){
        return DwmSetWindowAttribute(handle,attribute,ref value,4)>=0;
    }
    static Brush Tint(byte alpha,byte shade){
        var brush=new SolidColorBrush(Color.FromArgb(alpha,shade,shade,shade));
        brush.Freeze();return brush;
    }
    void PolishWindow(bool dark) {
        var outer=W.Content as Border;
        if(outer==null)return;
        if(!localTest&&SystemParameters.HighContrast) {
            foreach(var pair in new[]{"Main","Bar","Detail","Search","Button","Chosen"})W.Resources[pair]=SystemColors.WindowBrush;
            foreach(var pair in new[]{"Ink","Muted","Stroke","Offline"})W.Resources[pair]=SystemColors.WindowTextBrush;
            foreach(var pair in new[]{"Accent","Active","Green","Hover"})W.Resources[pair]=SystemColors.HighlightBrush;
            W.Resources["Knob"]=SystemColors.HighlightTextBrush;
            return;
        }
        // Subtle neutral backing for session 0, unsupported editions and opaque mode.
        if(dark) {
            var fallback=new LinearGradientBrush();
            fallback.StartPoint=new Point(0.06,0);fallback.EndPoint=new Point(.70,.88);
            fallback.GradientStops.Add(new GradientStop(Color.FromRgb(30,33,39),0));
            fallback.GradientStops.Add(new GradientStop(Color.FromRgb(26,32,48),.52));
            fallback.GradientStops.Add(new GradientStop(Color.FromRgb(29,33,45),1));
            fallback.Freeze();outer.Background=fallback;
        }
        if(localTest)return;
        W.SourceInitialized+=(sender,e)=>{
            try {
                var hwnd=new WindowInteropHelper(W).Handle;
                if(hwnd==IntPtr.Zero||SystemParameters.HighContrast)return;
                bool enabled;
                if(DwmIsCompositionEnabled(out enabled)<0||!enabled)return;
                Style(hwnd,20,dark?1:0);
                Style(hwnd,33,2);
                if(Environment.OSVersion.Version.Build<22621||SystemParameters.IsRemoteSession)return;
                object trans=Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","EnableTransparency",1);
                if(Convert.ToInt32(trans)!=1)return;
                var source=HwndSource.FromHwnd(hwnd);
                if(source==null||source.CompositionTarget==null||!Style(hwnd,38,2))return;
                var chrome=WindowChrome.GetWindowChrome(W);
                if(chrome==null||chrome.IsFrozen)return;
                chrome.GlassFrameThickness=new Thickness(-1);
                source.CompositionTarget.BackgroundColor=Colors.Transparent;
                // Let the shell supply the user's wallpaper tint. Respect the OS's solid fallback.
                W.Background=Brushes.Transparent;
                outer.Background=dark?Tint(18,0):Tint(24,255);
                W.Resources["Main"]=dark?Tint(13,255):Tint(130,255);
                W.Resources["Detail"]=dark?Tint(13,255):Tint(190,255);
                W.Resources["Search"]=dark?Tint(14,255):Tint(210,255);
            }catch { /* The solid WPF palette is always usable without DWM. */ }
        };
    }
}
}
