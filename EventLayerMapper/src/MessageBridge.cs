using System.IO;
using System.Text.Json;
using System.Windows.Threading;
using AcApp = Autodesk.AutoCAD.ApplicationServices.Core.Application;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace EventLayerMapper;

/// <summary>
/// Routes messages between WebView2 (JS) and AutoLISP commands via
/// JSON file exchange.
///
/// Flow: JS postMessage → C# writes elm_params.json → invokes LISP
///       → LISP writes elm_result.json → C# polls for file → sends back to JS
///
/// Uses a WPF DispatcherTimer for polling, which fires on the same thread
/// as the WebView2 message handlers, avoiding all cross-thread issues.
/// </summary>
public class MessageBridge
{
    private readonly WebView2 _webView;
    private string? _pendingAction;
    private DispatcherTimer? _pollTimer;
    private int _pollCount;
    private static readonly string TempDir;

    private const int PollIntervalMs = 100;
    private const int MaxPollAttempts = 3000; // 100ms * 3000 = 5 minutes

    internal static string ExchangeDir => TempDir;

    static MessageBridge()
    {
        TempDir = Path.Combine(
            Path.GetTempPath(), "EventLayerMapper");
        Directory.CreateDirectory(TempDir);
    }

    public static string ParamsPath => Path.Combine(TempDir, "elm_params.json");
    public static string ResultPath => Path.Combine(TempDir, "elm_result.json");

    public static string RootDir => PaletteHost.ResolveContentRoot();

    public MessageBridge(WebView2 webView)
    {
        _webView = webView;
        _webView.CoreWebView2InitializationCompleted += OnWebViewReady;
    }

    private void OnWebViewReady(object? sender, CoreWebView2InitializationCompletedEventArgs e)
    {
        if (!e.IsSuccess) return;
        _webView.CoreWebView2.WebMessageReceived += OnMessageFromJs;
    }

    private void OnMessageFromJs(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        try
        {
            var raw = e.WebMessageAsJson;
            using var jsonDoc = JsonDocument.Parse(raw);
            var root = jsonDoc.RootElement;

            var action = root.GetProperty("action").GetString() ?? "";
            var lispCmd = ActionToCommand(action);

            if (root.TryGetProperty("params", out var paramsEl))
                File.WriteAllText(ParamsPath, paramsEl.GetRawText());
            else
                File.WriteAllText(ParamsPath, "{}");

            if (File.Exists(ResultPath))
                File.Delete(ResultPath);

            _pendingAction = action;

            var doc = AcApp.DocumentManager.MdiActiveDocument;
            if (doc != null)
            {
                doc.SendStringToExecute($"{lispCmd}\n", true, false, false);
            }

            StartPolling();
        }
        catch (System.Exception ex)
        {
            SendToJs(JsonSerializer.Serialize(new
            {
                error = ex.Message,
                action = _pendingAction ?? "unknown"
            }));
        }
    }

    private void StartPolling()
    {
        StopPolling();
        _pollCount = 0;

        _pollTimer = new DispatcherTimer(DispatcherPriority.Background, _webView.Dispatcher)
        {
            Interval = TimeSpan.FromMilliseconds(PollIntervalMs)
        };
        _pollTimer.Tick += OnPollTick;
        _pollTimer.Start();
    }

    private void StopPolling()
    {
        if (_pollTimer != null)
        {
            _pollTimer.Stop();
            _pollTimer.Tick -= OnPollTick;
            _pollTimer = null;
        }
    }

    private void OnPollTick(object? sender, EventArgs e)
    {
        _pollCount++;

        if (_pollCount > MaxPollAttempts)
        {
            StopPolling();
            if (_pendingAction != null)
            {
                var action = _pendingAction;
                _pendingAction = null;
                SendToJs(JsonSerializer.Serialize(new
                {
                    error = "Timeout waiting for LISP result",
                    action
                }));
            }
            return;
        }

        if (_pendingAction == null) return;

        try
        {
            if (!File.Exists(ResultPath)) return;

            var action = _pendingAction;
            _pendingAction = null;
            StopPolling();

            var json = File.ReadAllText(ResultPath);
            SendToJs(json);
        }
        catch (IOException)
        {
            // File still being written by LISP; next tick will retry
        }
        catch (System.Exception ex)
        {
            var action = _pendingAction;
            _pendingAction = null;
            StopPolling();
            SendToJs(JsonSerializer.Serialize(new
            {
                error = ex.Message,
                action = action ?? "unknown"
            }));
        }
    }

    private void SendToJs(string json)
    {
        _webView.CoreWebView2?.PostWebMessageAsString(json);
    }

    private static string ActionToCommand(string action) =>
        action.ToUpperInvariant();
}
