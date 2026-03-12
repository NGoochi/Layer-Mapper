using System.IO;
using System.Text.Json;
using System.Windows.Threading;
using AcApp = Autodesk.AutoCAD.ApplicationServices.Core.Application;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace EventLayerMapper;

public class MessageBridge
{
    private readonly WebView2 _webView;
    private string? _pendingAction;
    private DispatcherTimer? _pollTimer;
    private int _pollCount;
    private string _lastProgressText = "";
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
    public static string TargetMapPath => Path.Combine(TempDir, "elm_target_map.txt");
    public static string ProgressPath => Path.Combine(TempDir, "elm_progress.txt");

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

            // For apply-layers: write a fast TSV target map so LISP can
            // skip the slow JSON parse entirely.
            if (action.Equals("elm-apply-layers", StringComparison.OrdinalIgnoreCase))
                WriteTargetMapFile(root);

            // Clean up stale files from previous commands
            if (File.Exists(ResultPath)) File.Delete(ResultPath);
            if (File.Exists(ProgressPath)) File.Delete(ProgressPath);
            var tmpPath = ResultPath + ".tmp";
            if (File.Exists(tmpPath)) File.Delete(tmpPath);

            _pendingAction = action;
            _lastProgressText = "";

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

    private void WriteTargetMapFile(JsonElement root)
    {
        try
        {
            if (!root.TryGetProperty("params", out var p)) return;

            using var writer = new StreamWriter(TargetMapPath, false, System.Text.Encoding.UTF8);

            if (p.TryGetProperty("assignments", out var assignments) &&
                assignments.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in assignments.EnumerateArray())
                {
                    var name = item.GetProperty("name").GetString();
                    var layer = item.GetProperty("layer").GetString();
                    if (name != null && layer != null)
                        writer.WriteLine($"{name}\t{layer}");
                }
            }

            if (p.TryGetProperty("overrides", out var overrides) &&
                overrides.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in overrides.EnumerateArray())
                {
                    var name = item.GetProperty("name").GetString();
                    var layer = item.GetProperty("layer").GetString();
                    if (name != null && layer != null)
                        writer.WriteLine($"{name}\t{layer}");
                }
            }
        }
        catch { }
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

        // Forward progress updates to JS without resolving the pending action
        TrySendProgress();

        try
        {
            if (!File.Exists(ResultPath)) return;

            var json = File.ReadAllText(ResultPath);

            if (string.IsNullOrWhiteSpace(json) || json.Length < 2)
                return;

            var action = _pendingAction;
            _pendingAction = null;
            StopPolling();

            try { if (File.Exists(ProgressPath)) File.Delete(ProgressPath); } catch { }

            SendToJs(json);
        }
        catch (IOException)
        {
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

    private void TrySendProgress()
    {
        try
        {
            if (!File.Exists(ProgressPath)) return;
            var text = File.ReadAllText(ProgressPath).Trim();
            if (string.IsNullOrEmpty(text) || text == _lastProgressText) return;
            _lastProgressText = text;
            SendToJs(JsonSerializer.Serialize(new { _progress = text }));
        }
        catch { }
    }

    private void SendToJs(string json)
    {
        _webView.CoreWebView2?.PostWebMessageAsString(json);
    }

    private static string ActionToCommand(string action) =>
        action.ToUpperInvariant();
}
