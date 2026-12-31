using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Text;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Controls;
using System.Windows.Shapes;
using FilePath=System.IO.Path;

namespace TailnetCN {
// A single CurrentUser-protected thumbnail, bound to this profile and picture URL.
// No cookies, bearer tokens or profile URLs are saved to disk.
internal static class ProfileStore {
    const int MaxBytes=2097152;
    static readonly byte[] header=Encoding.ASCII.GetBytes("TailnetCN.Portrait.1\n");
    static readonly string root=FilePath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"TailnetCN");
    static readonly string path=FilePath.Combine(root,"Portrait.bin");
    static readonly string[] providers={"lh1.googleusercontent.com","lh2.googleusercontent.com","lh3.googleusercontent.com",
        "lh4.googleusercontent.com","lh5.googleusercontent.com","lh6.googleusercontent.com","avatars.githubusercontent.com",
        "secure.gravatar.com","www.gravatar.com","gravatar.com"};
    internal static bool Trusted(string value) {
        Uri u;
        return !String.IsNullOrEmpty(value)&&value.Length<=4096&&Uri.TryCreate(value,UriKind.Absolute,out u)
            &&u.Scheme=="https"&&u.Port==443&&u.Fragment==""&&u.UserInfo==""&&providers.Contains(u.DnsSafeHost.ToLowerInvariant());
    }
    static byte[] Identity(State state) {
        if(String.IsNullOrWhiteSpace(state.Login)||!Trusted(state.PictureURL))return null;
        using(var digest=SHA256.Create())return digest.ComputeHash(Encoding.UTF8.GetBytes(state.Login.Trim().ToLowerInvariant()+"\n"+state.PictureURL));
    }
    internal static string Key(State state) {
        var id=Identity(state);return id==null?"":BitConverter.ToString(id).Replace("-","").ToLowerInvariant();
    }
    static bool PlainFile(string file){return (File.GetAttributes(file)&FileAttributes.ReparsePoint)==0;}
    static bool OwnFile(){
        if(!Directory.Exists(root)||!PlainFile(root)||!File.Exists(path)||!PlainFile(path))return false;
        var info=new FileInfo(path);
        if(info.Length<=header.Length||info.Length>MaxBytes+8192)return false;
        byte[] start=new byte[header.Length];
        using(var stream=File.OpenRead(path))return stream.Read(start,0,start.Length)==start.Length&&start.SequenceEqual(header);
    }
    internal static void Purge(){
        try{if(OwnFile())File.Delete(path);}catch{}
    }
    internal static BitmapSource Read(State state){
        try{
            var key=Identity(state);
            if(key==null||!OwnFile())return null;
            var encrypted=File.ReadAllBytes(path).Skip(header.Length).ToArray();
            return Decode(ProtectedData.Unprotect(encrypted,key,DataProtectionScope.CurrentUser));
        } catch{return null;}
    }
    internal static bool Recent {
        get {try{return OwnFile()&&File.GetLastWriteTimeUtc(path)>DateTime.UtcNow.AddDays(-1);}catch{return false;}}
    }
    internal static void Store(State state,byte[] data) {
        var key=Identity(state);
        if(key==null||Decode(data)==null)throw new InvalidDataException();
        Directory.CreateDirectory(root);
        if(!PlainFile(root)||(File.Exists(path)&&!OwnFile()))throw new IOException();
        string temp=FilePath.Combine(root,Guid.NewGuid().ToString("N")+".tmp");
        byte[] encrypted=ProtectedData.Protect(data,key,DataProtectionScope.CurrentUser);
        try{
            using(var file=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
                file.Write(header,0,header.Length);file.Write(encrypted,0,encrypted.Length);
            }
            if(File.Exists(path))File.Replace(temp,path,null);else File.Move(temp,path);
        }finally{if(File.Exists(temp))File.Delete(temp);}
    }
    internal static BitmapSource Decode(byte[] bytes) {
        if(bytes==null||bytes.Length<16||bytes.Length>MaxBytes)return null;
        bool known=(bytes[0]==0x89&&bytes[1]==0x50&&bytes[2]==0x4e&&bytes[3]==0x47)
            ||(bytes[0]==0xff&&bytes[1]==0xd8)||(bytes[0]==0x47&&bytes[1]==0x49&&bytes[2]==0x46);
        if(!known)return null;
        using(var stream=new MemoryStream(bytes,false)) {
            var frame=BitmapFrame.Create(stream,BitmapCreateOptions.DelayCreation,BitmapCacheOption.None);
            int width=frame.PixelWidth,height=frame.PixelHeight;
            if(Math.Min(width,height)<8||Math.Max(width,height)>4096)return null;
            using(var input=new MemoryStream(bytes,false)) {
                var pic=new BitmapImage();pic.BeginInit();
                pic.CacheOption=BitmapCacheOption.OnLoad;pic.StreamSource=input;
                if(width>=height&&width>256)pic.DecodePixelWidth=256;
                else if(height>256)pic.DecodePixelHeight=256;
                pic.EndInit();pic.Freeze();return pic;
            }
        }
    }
    internal static async Task<byte[]> Fetch(State state,CancellationToken token) {
        if(String.IsNullOrEmpty(Key(state)))return null;
        using(var handler=new HttpClientHandler{
            AllowAutoRedirect=false,UseCookies=false,UseDefaultCredentials=false,UseProxy=true,
            Proxy=WebRequest.GetSystemWebProxy(),SslProtocols=SslProtocols.Tls12
        })
        using(var client=new HttpClient(handler)){
            client.Timeout=TimeSpan.FromSeconds(12);client.MaxResponseContentBufferSize=MaxBytes;
            client.DefaultRequestHeaders.UserAgent.ParseAdd("TailnetCN/1.3");
            client.DefaultRequestHeaders.Accept.ParseAdd("image/jpeg, image/png, image/gif");
            using(var response=await client.GetAsync(state.PictureURL,token).ConfigureAwait(false)){
                if(!response.IsSuccessStatusCode||response.Content.Headers.ContentType==null||
                    !response.Content.Headers.ContentType.MediaType.StartsWith("image/",StringComparison.OrdinalIgnoreCase))return null;
                return await response.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
            }
        }
    }
}
internal sealed partial class Panel {
    string photoKey="";
    internal BitmapSource portrait;
    CancellationTokenSource photoRequest;
    DateTime refreshPhoto=DateTime.MinValue;
    Grid accountFace;
    internal static string Initials(State person,bool large=false) {
        string text=String.IsNullOrWhiteSpace(person.Account)?person.Login:person.Account;
        if(String.IsNullOrWhiteSpace(text))return "";
        var names=text.Trim().Split(new[]{' ','\t'},StringSplitOptions.RemoveEmptyEntries);
        string initial=System.Globalization.StringInfo.GetNextTextElement(names[0]);
        if(large&&names.Length>1)initial+=System.Globalization.StringInfo.GetNextTextElement(names[names.Length-1]);
        return initial.ToUpperInvariant();
    }
    internal static void PaintPortrait(Grid frame,TextBlock label,Ellipse picture,State person,BitmapSource value,bool large) {
        var text=Initials(person,large);
        label.Text=text.Length==0?"\uE77B":text;
        label.FontFamily=new FontFamily(text.Length==0?"Segoe Fluent Icons, Segoe MDL2 Assets":"Segoe UI Variable Text, Microsoft YaHei UI, Segoe UI");
        label.Visibility=value==null?Visibility.Visible:Visibility.Collapsed;
        var back=(Ellipse)frame.Children[0];
        back.Fill=value==null?FaceFallback():Paint("#FFDADCE0");
        var darkInk=frame.TryFindResource("Ink") as SolidColorBrush;
        picture.Stroke=darkInk!=null&&darkInk.Color.R>128?Paint("#2AFFFFFF"):Paint("#20000000");
        if(value==null)picture.Fill=Brushes.Transparent;
        else{
            var b=new ImageBrush(value){Stretch=Stretch.UniformToFill,AlignmentX=AlignmentX.Center,AlignmentY=AlignmentY.Center};
            b.Freeze();picture.Fill=b;
        }
        RenderOptions.SetBitmapScalingMode(picture,BitmapScalingMode.HighQuality);
        System.Windows.Automation.AutomationProperties.SetName(frame,"账户头像");
    }
    internal Grid AccountFace(){
        var g=accountFace=new Grid{Width=52,Height=52,Margin=new Thickness(0,0,14,0)};
        var bg=new Ellipse{Fill=FaceFallback()};
        var t=Text("",21,"Ink",true);t.Foreground=Brushes.White;t.HorizontalAlignment=HorizontalAlignment.Center;
        var photo=new Ellipse{Stroke=Paint("#26000000"),StrokeThickness=0.65};
        g.Children.Add(bg);g.Children.Add(t);g.Children.Add(photo);
        PaintPortrait(g,t,photo,state,portrait,true);
        return g;
    }
    static Brush FaceFallback(){
        var brush=new LinearGradientBrush(Color.FromRgb(48,122,202),Color.FromRgb(82,77,167),48);
        brush.Freeze();return brush;
    }
    internal void ShowPortrait(){
        var box=Get<Grid>("Avatar");
        Get<Button>("Account").ToolTip=String.IsNullOrEmpty(state.Account)?"账户设置":state.Account+" · 账户设置";
        PaintPortrait(box,Get<TextBlock>("Initial"),Get<Ellipse>("AvatarImage"),state,portrait,false);
        if(accountFace!=null)PaintPortrait(accountFace,(TextBlock)accountFace.Children[1],(Ellipse)accountFace.Children[2],state,portrait,true);
    }
    void ForgetPhoto(){
        if(photoRequest!=null){photoRequest.Cancel();photoRequest.Dispose();photoRequest=null;}
        portrait=null;photoKey="";refreshPhoto=DateTime.MinValue;
    }
    internal async void ProfileChanged(){
        var person=state;
        string key=ProfileStore.Key(person);
        if(key!=photoKey) {
            ForgetPhoto();photoKey=key;
            if(!localTest&&person.Backend=="NeedsLogin"&&key=="")ProfileStore.Purge();
        }
        ShowPortrait();
        if(localTest||closed||key==""||photoRequest!=null||DateTime.UtcNow<refreshPhoto)return;
        var pending=photoRequest=new CancellationTokenSource();
        var cancel=pending.Token;
        refreshPhoto=DateTime.UtcNow.AddMinutes(5);
        try{
            var copy=await Task.Run(()=>ProfileStore.Read(person),cancel);
            if(closed||cancel.IsCancellationRequested||key!=photoKey)return;
            if(copy!=null){
                portrait=copy;ShowPortrait();
                if(ProfileStore.Recent){refreshPhoto=DateTime.UtcNow.AddHours(1);return;}
            }
            byte[] buffer=await Task.Run(()=>ProfileStore.Fetch(person,cancel),cancel);
            if(buffer==null||cancel.IsCancellationRequested||key!=photoKey||closed)return;
            var next=await Task.Run(()=>ProfileStore.Decode(buffer),cancel);
            if(next==null||cancel.IsCancellationRequested||key!=photoKey||closed)return;
            portrait=next;ShowPortrait();refreshPhoto=DateTime.UtcNow.AddHours(1);
            await Task.Run(()=>{if(!cancel.IsCancellationRequested)ProfileStore.Store(person,buffer);},cancel);
        }catch{ /* Keep the matching cached photo, or the fixed-size name placeholder. */ }
        finally{if(photoRequest==pending){photoRequest=null;pending.Dispose();}}
    }
}
}
