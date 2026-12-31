// Include only in the off-screen gallery executable (/main:TailnetCN.Gallery).
// Gallery <synthetic-status.json> <new-directory> [Noto-font-directory]
// The optional directory overrides GALLERY_FONT_DIR for this process.
using System;
using System.Globalization;
using Dict = System.Collections.Generic.Dictionary<string,object>;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace TailnetCN {
// These in-memory constructors only exist in the gallery executable.
internal sealed partial class DropFile {
    internal DropFile(string name, long length) {
        Name = ReceiveName = name;
        Size = length;
    }
}
internal sealed partial class DropBatch {
    internal static DropBatch Example(Device target, DropFile[] entries) {
        return new DropBatch(target, entries);
    }
}

internal sealed partial class Panel {
    // Review.cs sizes even an unopened dialog against WorkArea. Keep the metrics
    // local to this gallery build of Panel, independent of an interactive desktop.
    private static class SystemParameters {
        internal static Rect WorkArea { get { return new Rect(0, 0, 1440, 1080); } }
        internal static bool HighContrast { get { return false; } }
        internal static bool ClientAreaAnimation { get { return false; } }
        internal static bool IsRemoteSession { get { return false; } }
    }

    // Exercise the settings refresh path without writing to the runner's clipboard.
    internal void VerifyVersions() {
        if (!localTest) throw new InvalidOperationException();
        string panelOnly = "Tailnet CN v" + typeof(Panel).Assembly.GetName().Version.ToString(3);
        state = new State { Backend = "Checking" };
        Navigate(3);
        if (!settingsVersion.Text.Contains("正在读取") || aboutVersions.Summary != panelOnly)
            throw new InvalidDataException();
        state.Backend = "Running";
        state.Version = "1.90.8";
        Render();
        if (!settingsVersion.Text.Contains("1.90.8") || aboutVersions.Summary != panelOnly + "，Tailscale v1.90.8")
            throw new InvalidDataException();
        foreach (var invalid in new[] { "", "1.90.8\ndemo@example.invalid", "192.0.2.1" }) {
            state.Version = invalid;
            Render();
            if (!settingsVersion.Text.Contains("未读取到") || aboutVersions.Summary != panelOnly)
                throw new InvalidDataException();
        }
        Console.WriteLine("About versions verified");
    }

    internal FrameworkElement GalleryResult(DropBatch batch) {
        if (!localTest || transferClient != null || selected != batch.To.Id ||
            !DropBatch.Available(state, batch.To)) throw new InvalidOperationException();
        transfer = batch;
        detailsOpen = true;
        detailPage = 0;
        Render();
        if (dropArea == null) throw new InvalidOperationException();
        return dropArea;
    }
}

internal static class Gallery {
    const int Scale = 2;
    static string[] Names;
    static long[] Sizes;

    static string LocalPath(string path) {
        string full = Path.GetFullPath(path);
        if (full.Length < 3 || full[1] != ':' || full[2] != Path.DirectorySeparatorChar)
            throw new ArgumentException();
        return full;
    }

    static State ReadDemo(string path) {
        var payload = File.ReadAllText(path, Encoding.UTF8);
        var rows = TS.Field(TS.Decode(payload), "GalleryFiles") as object[];
        if (rows == null || rows.Length != 3) throw new InvalidDataException();
        Names = rows.Select(row => TS.Str((Dict)row, "name")).ToArray();
        Sizes = rows.Select(row => Convert.ToInt64(TS.Field((Dict)row, "bytes"))).ToArray();
        if (Names.Any(n => String.IsNullOrEmpty(n) || Path.GetFileName(n) != n) ||
            Sizes.Any(size => size <= 0)) throw new InvalidDataException();
        var state = TS.Parse(new Reply { Text = payload });
        // Fail closed on an unexpected status. Never display profile fields or alerts.
        string[] ids = { "self", "peer", "phone", "lab", "tablet" };
        if (!state.Running || state.Alerts.Count != 0 || state.Devices.Count != ids.Length ||
            ids.Any(id => !state.Devices.Any(d => d.NodeId == id)) ||
            !state.Devices.Any(d => d.Local && d.Id == "self" && d.OS == "Windows") ||
            state.Devices.Any(d => !d.Domain.EndsWith(".example.invalid", StringComparison.OrdinalIgnoreCase)))
            throw new InvalidDataException();
        state.Login = state.Account = "模拟用户";
        state.PictureURL = String.Empty;
        return state;
    }

    static FontFamily Font(string directory) {
        const string latin = "Segoe UI Variable Text, Segoe UI, ";
        const string installed = "Microsoft YaHei UI, Microsoft YaHei, Noto Sans CJK SC, Noto Sans SC, Source Han Sans SC, SimSun";
        if (String.IsNullOrWhiteSpace(directory)) return new FontFamily(latin + installed);

        // One private family resolves both the Regular and Bold OTFs. Leave
        // explicit icon families on the product's controls and glyphs intact.
        var location = new Uri(LocalPath(directory).TrimEnd('\\', '/') + Path.DirectorySeparatorChar);
        const string noto = "./#Noto Sans CJK SC";
        var face = new Typeface(new FontFamily(location, noto),
            FontStyles.Normal, FontWeights.Normal, FontStretches.Normal);
        GlyphTypeface glyph;
        if (!face.TryGetGlyphTypeface(out glyph) ||
            !"中文设备传输重试".All(c => glyph.CharacterToGlyphMap.ContainsKey(c)))
            throw new InvalidDataException();
        return new FontFamily(location, latin + noto + ", " + installed);
    }

    static DropBatch ExampleResult(Device target) {
        var files = new DropFile[Names.Length];
        for (int i = 0; i < files.Length; ++i) {
            var file = new DropFile(Names[i], Sizes[i]);
            // The product lists failures first. Keep both views in the same order.
            file.Step = i == 0 ? DropStep.Failed : DropStep.Sent;
            file.Reason = i == 0 ? "传输失败" : String.Empty;
            file.Original = i == 0 ? "connection timed out" : String.Empty;
            files[i] = file;
        }
        var batch = DropBatch.Example(target, files);
        batch.Attempted = batch.AttemptSize = files.Length;
        batch.Succeeded = files.Length - 1;
        return batch;
    }

    static T Descendant<T>(DependencyObject parent) where T : DependencyObject {
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(parent); ++i) {
            var child = VisualTreeHelper.GetChild(parent, i);
            var found = child as T ?? Descendant<T>(child);
            if (found != null) return found;
        }
        return null;
    }

    static void Arrange(FrameworkElement root, Size size) {
        root.Measure(size);
        root.Arrange(new Rect(size));
        root.UpdateLayout();
        // Realize the review's data templates and finish deferred bindings.
        root.Dispatcher.Invoke(DispatcherPriority.Background, new Action(root.UpdateLayout));
        root.UpdateLayout();
    }

    static BitmapSource Capture(Window window, ScrollViewer pane, FrameworkElement section) {
        var root = (FrameworkElement)window.Content;
        root.UseLayoutRounding = root.SnapsToDevicePixels = true;
        System.Windows.Documents.TextElement.SetFontFamily(root, window.FontFamily);
        System.Windows.Documents.TextElement.SetFontSize(root, window.FontSize);
        TextOptions.SetTextRenderingMode(root, TextRenderingMode.Grayscale);
        TextOptions.SetTextFormattingMode(root, TextFormattingMode.Ideal);
        Arrange(root, new Size(window.Width, window.Height));
        if (pane == null) pane = Descendant<ScrollViewer>(root);
        if (pane == null || pane.ViewportHeight <= 0) throw new InvalidOperationException();

        // Both native scroll viewers use pixel units. Let the selected font set
        // the final height, including the last device row or last review entry.
        window.Height = Math.Ceiling(window.Height + pane.ExtentHeight - pane.ViewportHeight);
        Arrange(root, new Size(window.Width, window.Height));
        if (pane.ScrollableHeight > 1) throw new InvalidOperationException();
        var image = new RenderTargetBitmap((int)window.Width * Scale, (int)window.Height * Scale,
            96 * Scale, 96 * Scale, PixelFormats.Pbgra32);
        image.Render(root);
        image.Freeze();
        if (section == null) return image;

        // Preserve the actual detail background, file drop zone and expanded
        // result. The section label has 30 DIPs of space above it in Panel.cs.
        var origin = section.TranslatePoint(new Point(), root);
        const int inset = 20;
        var rect = new Int32Rect(
            (int)Math.Round((origin.X - inset) * Scale),
            (int)Math.Round((origin.Y + 30 - inset) * Scale),
            (int)Math.Round((section.ActualWidth + 2 * inset) * Scale),
            (int)Math.Round((section.ActualHeight - 30 + 2 * inset) * Scale));
        return new CroppedBitmap(image, rect);
    }

    static BitmapSource DeviceView(Panel panel, DropBatch result) {
        var window = panel.W;
        window.Width = 1120;
        window.Height = 794;
        panel.Size();
        FrameworkElement section = null;
        if (result == null) panel.Render();
        else section = panel.GalleryResult(result);
        // The header's ancestor binding has no presented Window off screen.
        Descendant<Image>((Grid)window.FindName("Header")).Source = window.Icon;
        ((TextBlock)window.FindName("Initial")).FontFamily = window.FontFamily;
        return Capture(window, (ScrollViewer)window.FindName("DetailsScroll"), section);
    }

    static void Save(string directory, string name, BitmapSource source) {
        var png = new PngBitmapEncoder();
        png.Frames.Add(BitmapFrame.Create(source));
        using (var output = new FileStream(Path.Combine(directory, name),
            FileMode.CreateNew, FileAccess.Write, FileShare.None)) png.Save(output);
    }

    // Check the embedded resource with the panel's own loader, without starting the CLI.
    static void CheckGlossary() {
        if (ZH.Rules.Count == 0 || ZH.Rules.Count != ZH.Rows.Count(r => r.p.Length != 0))
            throw new InvalidDataException();
        foreach (var row in ZH.Rules) {
            if (row.pattern.GetGroupNumbers().Length != row.t.Length || row.t.Length != row.f.Length + 1 ||
                row.f.Any(flag => flag != '0' && flag != '1')) throw new InvalidDataException();
        }
        if (ZH.Translate("permission denied") != "权限不足" ||
            ZH.Translate("3 days") != "3 天" ||
            ZH.Translate("ping: permission denied") != "连接测试失败（权限不足）")
            throw new InvalidDataException();
        Console.WriteLine("Glossary verified · {0} entries · {1} templates · 3 examples",
            ZH.Rows.Length, ZH.Rules.Count);
    }

    [STAThread]
    public static int Main(string[] args) {
        if (args.Length != 2 && args.Length != 3) {
            Console.Error.WriteLine("Gallery <synthetic-status.json> <new-directory> [Noto-font-directory]");
            return 2;
        }
        string stage = "output directory";
        Application app = null;
        try {
            var output = LocalPath(args[1]);
            if (Directory.Exists(output) || File.Exists(output)) throw new IOException();
            Thread.CurrentThread.CurrentCulture = Thread.CurrentThread.CurrentUICulture =
                CultureInfo.GetCultureInfo("zh-CN");
            stage = "shared glossary";
            CheckGlossary();
            stage = "synthetic Windows status and Mac peer";
            var state = ReadDemo(LocalPath(args[0]));
            var target = state.Devices.Single(d => d.Id == "peer");
            if (target.OS != "macOS" || !DropBatch.CanSend(target) || target.IP6.Length == 0)
                throw new InvalidDataException();

            stage = "WPF fonts";
            app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(app.Dispatcher));
            var font = Font(args.Length == 3 ? args[2] : Environment.GetEnvironmentVariable("GALLERY_FONT_DIR"));
            BitmapSource devices, confirm, retry;
            stage = "devices";
            var light = new Panel(true, false) { state = state, selected = target.Id };
            try {
                light.W.FontFamily = font;
                devices = DeviceView(light, null);
                stage = "about versions";
                light.VerifyVersions();
            } finally { light.W.Close(); }

            stage = "confirmation";
            var dark = new Panel(true, true) { state = state, selected = target.Id };
            try {
                dark.W.FontFamily = font;
                var review = dark.CreateReview(target, Names, Sizes, false);
                try {
                    review.Width = 560;
                    review.Height = 320;
                    confirm = Capture(review, null, null);
                } finally { review.Close(); }
                stage = "retry";
                retry = DeviceView(dark, ExampleResult(target));
            } finally { dark.W.Close(); }

            stage = "PNG export";
            Directory.CreateDirectory(output);
            Save(output, "windows-devices.png", devices);
            Save(output, "windows-confirm.png", confirm);
            Save(output, "windows-retry.png", retry);
            return 0;
        } catch (Exception error) {
            Console.Error.WriteLine("Gallery failed during {0} ({1}).", stage, error.GetType().Name);
            return 1;
        } finally {
            if (app != null) app.Shutdown();
        }
    }
}
}
