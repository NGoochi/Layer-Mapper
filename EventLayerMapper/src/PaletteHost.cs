using System.IO;
using System.Windows;
using System.Windows.Controls;
using Autodesk.AutoCAD.ApplicationServices;
using Autodesk.AutoCAD.Runtime;
using Autodesk.AutoCAD.Windows;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

[assembly: CommandClass(typeof(EventLayerMapper.PaletteHost))]

namespace EventLayerMapper;

public class PaletteHost
{
    private static PaletteSet? _paletteSet;
    private static WebView2? _webView;
    private static MessageBridge? _bridge;

    internal static WebView2? WebView => _webView;

    [CommandMethod("ELM-RELOAD", CommandFlags.Session)]
    public static void ReloadPalette()
    {
        var doc = Autodesk.AutoCAD.ApplicationServices.Core.Application
            .DocumentManager.MdiActiveDocument;
        if (_webView?.CoreWebView2 == null)
        {
            doc?.Editor.WriteMessage(
                "\n[ELM] Palette not yet loaded \u2014 type ELM first.");
            return;
        }
        _webView.CoreWebView2.Reload();
        doc?.Editor.WriteMessage(
            "\n[ELM] Palette reloaded (palette.html / palette.js re-fetched from disk).");
    }

    [CommandMethod("ELM", CommandFlags.Session)]
    public static void ShowPalette()
    {
        if (_paletteSet == null)
        {
            _paletteSet = new PaletteSet(
                "Event Layer Mapper",
                new Guid("A1E7F3C0-8B2D-4E5A-9F1C-D3B6A8E2F4C7"))
            {
                MinimumSize = new System.Drawing.Size(280, 400),
                DockEnabled = DockSides.Left | DockSides.Right,
                Style = PaletteSetStyles.ShowAutoHideButton
                      | PaletteSetStyles.ShowCloseButton
                      | PaletteSetStyles.Snappable
            };

            var host = new System.Windows.Forms.Integration.ElementHost
            {
                Dock = System.Windows.Forms.DockStyle.Fill
            };

            var wpfHost = new WebViewHost();
            host.Child = wpfHost;

            _webView = wpfHost.WebViewControl;
            _paletteSet.Add("Layer Mapper", host);

            _bridge = new MessageBridge(_webView);
            InitializeWebView(wpfHost);
        }

        _paletteSet.Visible = true;
    }

    private static async void InitializeWebView(WebViewHost host)
    {
        try
        {
            var userDataFolder = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "EventLayerMapper", "WebView2");
            Directory.CreateDirectory(userDataFolder);

            var env = await CoreWebView2Environment.CreateAsync(null, userDataFolder);
            await host.WebViewControl.EnsureCoreWebView2Async(env);

            host.WebViewControl.CoreWebView2.Settings.IsWebMessageEnabled = true;
            // Dev-friendly: right-click menu (Reload, Inspect) and F12 dev tools.
            // The right-click menu is the only way to manually refresh the palette
            // after editing palette.html / palette.js without restarting AutoCAD.
            host.WebViewControl.CoreWebView2.Settings.AreDefaultContextMenusEnabled = true;
            host.WebViewControl.CoreWebView2.Settings.AreDevToolsEnabled = true;

            var rootDir = ResolveContentRoot();
            var uiDir = Path.Combine(rootDir, "ui");
            var htmlPath = Path.Combine(uiDir, "palette.html");

            // Map virtual hosts so fetch() works for local config/ui files
            host.WebViewControl.CoreWebView2.SetVirtualHostNameToFolderMapping(
                "elm.local", rootDir, CoreWebView2HostResourceAccessKind.Allow);

            if (File.Exists(htmlPath))
            {
                host.WebViewControl.CoreWebView2.Navigate(
                    "https://elm.local/ui/palette.html");
            }
            else
            {
                host.WebViewControl.CoreWebView2.NavigateToString(
                    $"<html><body style='background:#2d2d2d;color:#fff;font-family:system-ui'>" +
                    $"<p>palette.html not found at:<br><code>{htmlPath}</code></p></body></html>");
            }
        }
        catch (System.Exception ex)
        {
            Autodesk.AutoCAD.ApplicationServices.Core.Application.DocumentManager
                .MdiActiveDocument?.Editor.WriteMessage(
                    $"\n[ELM] WebView2 init error: {ex.Message}");
        }
    }

    /// <summary>
    /// Resolves the content root directory containing ui/, config/, bridge.lsp.
    /// Supports two layouts:
    ///   Dev:    EventLayerMapper/bin/EventLayerMapper.dll  -> root = ../
    ///   Bundle: EventLayerMapper.bundle/Contents/EventLayerMapper.dll -> root = ./
    /// </summary>
    internal static string ResolveContentRoot()
    {
        var dllDir = Path.GetDirectoryName(
            System.Reflection.Assembly.GetExecutingAssembly().Location) ?? "";
        var dirName = Path.GetFileName(dllDir);

        // Dev layout: DLL is in bin/, content is one level up
        if (dirName.Equals("bin", StringComparison.OrdinalIgnoreCase) ||
            dirName.Equals("Debug", StringComparison.OrdinalIgnoreCase) ||
            dirName.Equals("Release", StringComparison.OrdinalIgnoreCase))
        {
            var parent = Path.GetFullPath(Path.Combine(dllDir, ".."));
            if (Directory.Exists(Path.Combine(parent, "ui")))
                return parent;
        }

        // Bundle layout: DLL is alongside ui/ and config/ in Contents/
        if (Directory.Exists(Path.Combine(dllDir, "ui")))
            return dllDir;

        // Fallback: go up one level
        return Path.GetFullPath(Path.Combine(dllDir, ".."));
    }
}

public class WebViewHost : System.Windows.Controls.UserControl
{
    public WebView2 WebViewControl { get; }

    public WebViewHost()
    {
        WebViewControl = new WebView2();
        Content = WebViewControl;
    }
}
