# ============================================================================
#  Halo Notes — quick capture from the search bar + a full notes window.
#  Dot-sourced by Spotlight.ps1 (shares its script scope, theme and helpers).
#
#  Storage: one Markdown file per note in the notes folder (default
#  Documents\Halo Notes), with a tiny front-matter block:
#      ---
#      created: 2026-11-26T15:30:12
#      updated: 2026-11-26T15:41:03
#      pinned: false
#      tags: [work, idea]
#      ---
#      # Title
#      body ...
#  Tags are simply the #hashtags written in the note.
# ============================================================================

if (-not ('HaloNote' -as [type])) {
Add-Type -ReferencedAssemblies PresentationCore, PresentationFramework, WindowsBase, System.Xaml, Microsoft.VisualBasic -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

public class HaloNote : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    private void On(params string[] names) {
        PropertyChangedEventHandler h = PropertyChanged;
        if (h != null) foreach (string n in names) h(this, new PropertyChangedEventArgs(n));
    }
    private string title = "", body = "";
    private bool pinned;
    private DateTime created = DateTime.Now, updated = DateTime.Now;

    public string Path { get; set; }
    public DateTime FileTime { get; set; }          // last write time we know about (UTC)
    public bool IsNew { get; set; }                 // not written to disk yet

    public string Title { get { return title; } set { title = value ?? ""; On("Title", "DisplayTitle", "Tags", "TagsText"); } }
    public string Body  { get { return body; }  set { body = value ?? ""; On("Body", "Snippet", "Tags", "TagsText", "Words"); } }
    public bool Pinned  { get { return pinned; } set { pinned = value; On("Pinned", "PinGlyph"); } }
    public DateTime Created { get { return created; } set { created = value; On("Created"); } }
    public DateTime Updated { get { return updated; } set { updated = value; On("Updated", "UpdatedText"); } }

    public string DisplayTitle { get { return string.IsNullOrWhiteSpace(title) ? "Untitled" : title.Trim(); } }
    public string PinGlyph { get { return pinned ? "" : ""; } }
    public string Snippet {
        get {
            string s = HaloMarkdown.ToPlain(body).Replace("\r", " ").Replace("\n", " ");
            s = Regex.Replace(s, @"\s+", " ").Trim();
            if (s.Length == 0) return "No additional text";
            return s.Length > 140 ? s.Substring(0, 140) + "…" : s;
        }
    }
    private static readonly Regex TagRx = new Regex(@"(?<![\w#&/])#([\p{L}\p{Nd}_][\p{L}\p{Nd}_\-]*)", RegexOptions.Compiled);
    public string[] Tags {
        get {
            List<string> t = new List<string>();
            foreach (Match m in TagRx.Matches(title + "\n" + body)) {
                string v = m.Groups[1].Value.ToLowerInvariant();
                if (!Regex.IsMatch(v, @"^\d+$") && !t.Contains(v)) t.Add(v);   // "#1" is not a tag
            }
            return t.ToArray();
        }
    }
    public string TagsText { get { string[] t = Tags; return t.Length == 0 ? "" : "#" + string.Join("  #", t); } }
    public int Words { get { return Regex.Matches(title + " " + body, @"[\p{L}\p{Nd}]+").Count; } }
    public string UpdatedText { get { return HaloNotes.Relative(updated); } }
    public void RefreshTime() { On("UpdatedText"); }
    public string FullText { get { return (string.IsNullOrWhiteSpace(title) ? "" : title.Trim() + "\n\n") + body; } }
}

public static class HaloNotes {
    public static string Folder;
    public static readonly List<HaloNote> All = new List<HaloNote>();
    private static readonly CultureInfo En = CultureInfo.GetCultureInfo("en-US");
    private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false);

    public static string Relative(DateTime t) {
        DateTime now = DateTime.Now;
        TimeSpan d = now - t;
        if (d.TotalSeconds < 45) return "Just now";
        if (d.TotalMinutes < 60) return ((int)d.TotalMinutes) + " min ago";
        if (t.Date == now.Date) return t.ToString("HH:mm", En);
        if (t.Date == now.Date.AddDays(-1)) return "Yesterday";
        if (d.TotalDays < 7) return t.ToString("dddd", En);
        if (t.Year == now.Year) return t.ToString("d MMM", En);
        return t.ToString("d MMM yyyy", En);
    }

    // ---- load / parse / save --------------------------------------------------------
    public static void Load(string folder) {
        Folder = folder;
        Directory.CreateDirectory(folder);
        All.Clear();
        foreach (string f in Directory.GetFiles(folder, "*.md")) {
            HaloNote n = TryParse(f);
            if (n != null) All.Add(n);
        }
    }
    // Pick up notes added / edited / removed outside Halo. Returns true when anything changed.
    public static bool Rescan() {
        if (Folder == null || !Directory.Exists(Folder)) return false;
        bool changed = false;
        HashSet<string> onDisk = new HashSet<string>(Directory.GetFiles(Folder, "*.md"), StringComparer.OrdinalIgnoreCase);
        for (int i = All.Count - 1; i >= 0; i--) {
            HaloNote n = All[i];
            if (n.IsNew) continue;
            if (!onDisk.Contains(n.Path)) { All.RemoveAt(i); changed = true; continue; }
            DateTime w = File.GetLastWriteTimeUtc(n.Path);
            if (w != n.FileTime) {
                HaloNote fresh = TryParse(n.Path);
                if (fresh != null) { n.Title = fresh.Title; n.Body = fresh.Body; n.Pinned = fresh.Pinned; n.Created = fresh.Created; n.Updated = fresh.Updated; n.FileTime = fresh.FileTime; changed = true; }
            }
            onDisk.Remove(n.Path);
        }
        foreach (string f in onDisk) { HaloNote n = TryParse(f); if (n != null) { All.Add(n); changed = true; } }
        return changed;
    }
    public static HaloNote TryParse(string path) {
        try { return Parse(path, File.ReadAllText(path, Encoding.UTF8)); } catch { return null; }
    }
    public static HaloNote Parse(string path, string text) {
        HaloNote n = new HaloNote();
        n.Path = path;
        try { n.FileTime = File.GetLastWriteTimeUtc(path); } catch { }
        DateTime fileUpdated = DateTime.Now;
        try { fileUpdated = File.GetLastWriteTime(path); n.Created = File.GetCreationTime(path); } catch { }
        n.Updated = fileUpdated;
        text = (text ?? "").Replace("\r\n", "\n");
        if (text.Length > 0 && text[0] == (char)0xFEFF) text = text.Substring(1);
        if (text.StartsWith("---\n", StringComparison.Ordinal)) {
            int end = text.IndexOf("\n---", 4, StringComparison.Ordinal);
            if (end > 0) {
                string fm = text.Substring(4, end - 4);
                int after = text.IndexOf('\n', end + 4);
                text = after < 0 ? "" : text.Substring(after + 1);
                foreach (string raw in fm.Split('\n')) {
                    int c = raw.IndexOf(':'); if (c < 0) continue;
                    string k = raw.Substring(0, c).Trim().ToLowerInvariant(), v = raw.Substring(c + 1).Trim();
                    DateTime dt;
                    if (k == "created" && DateTime.TryParse(v, CultureInfo.InvariantCulture, DateTimeStyles.AssumeLocal, out dt)) n.Created = dt;
                    else if (k == "updated" && DateTime.TryParse(v, CultureInfo.InvariantCulture, DateTimeStyles.AssumeLocal, out dt)) n.Updated = dt;
                    else if (k == "pinned") n.Pinned = v.Equals("true", StringComparison.OrdinalIgnoreCase);
                }
            }
        }
        // title = first non-empty line (a leading "# " heading is the normal form)
        string[] lines = text.Split('\n');
        int i = 0;
        while (i < lines.Length && lines[i].Trim().Length == 0) i++;
        if (i < lines.Length) {
            n.Title = Regex.Replace(lines[i], @"^\s*#{1,6}\s*", "").Trim();
            i++;
            while (i < lines.Length && lines[i].Trim().Length == 0) i++;
            n.Body = string.Join("\n", lines, i, lines.Length - i).TrimEnd();
        }
        return n;
    }
    public static string Serialize(HaloNote n) {
        StringBuilder sb = new StringBuilder();
        sb.Append("---\n");
        sb.Append("created: ").Append(n.Created.ToString("yyyy-MM-ddTHH:mm:ss", CultureInfo.InvariantCulture)).Append('\n');
        sb.Append("updated: ").Append(n.Updated.ToString("yyyy-MM-ddTHH:mm:ss", CultureInfo.InvariantCulture)).Append('\n');
        sb.Append("pinned: ").Append(n.Pinned ? "true" : "false").Append('\n');
        string[] tags = n.Tags;
        if (tags.Length > 0) sb.Append("tags: [").Append(string.Join(", ", tags)).Append("]\n");
        sb.Append("---\n");
        sb.Append("# ").Append(n.Title.Trim()).Append("\n\n");
        sb.Append(n.Body.Replace("\r\n", "\n").TrimEnd()).Append('\n');
        return sb.ToString().Replace("\n", "\r\n");
    }
    // Atomic write (temp file + replace) so a crash can never leave a half-written note.
    public static void Save(HaloNote n) {
        Directory.CreateDirectory(Folder);
        if (string.IsNullOrEmpty(n.Path)) n.Path = UniquePath(n.Title);
        string tmp = n.Path + ".tmp";
        File.WriteAllText(tmp, Serialize(n), Utf8);
        if (File.Exists(n.Path)) {
            try { File.Replace(tmp, n.Path, null); }
            catch { File.Copy(tmp, n.Path, true); File.Delete(tmp); }
        } else File.Move(tmp, n.Path);
        n.FileTime = File.GetLastWriteTimeUtc(n.Path);
        n.IsNew = false;
    }
    public static string Slug(string title) {
        string s = (title ?? "").Trim();
        foreach (char c in System.IO.Path.GetInvalidFileNameChars()) s = s.Replace(c, ' ');
        s = Regex.Replace(s, @"[#\s]+", " ").Trim();
        if (s.Length > 60) s = s.Substring(0, 60).Trim();
        return s.Length == 0 ? "Note" : s;
    }
    public static string UniquePath(string title) {
        string b = Slug(title), p = System.IO.Path.Combine(Folder, b + ".md");
        int k = 2;
        while (File.Exists(p) || All.Any(x => string.Equals(x.Path, p, StringComparison.OrdinalIgnoreCase))) p = System.IO.Path.Combine(Folder, b + " " + (k++) + ".md");
        return p;
    }
    public static HaloNote Create(string title, string body, bool save) {
        HaloNote n = new HaloNote();
        n.Title = title ?? ""; n.Body = body ?? "";
        n.Created = DateTime.Now; n.Updated = DateTime.Now;
        n.IsNew = true;
        All.Add(n);
        if (save) Save(n);
        return n;
    }
    public static HaloNote Duplicate(HaloNote src) {
        HaloNote n = Create(src.Title + " (copy)", src.Body, false);
        Save(n);
        return n;
    }
    // Deletes to the Recycle Bin. Returns the file text so it can be restored (Undo).
    public static string Delete(HaloNote n) {
        string text = Serialize(n);
        All.Remove(n);
        if (!n.IsNew && File.Exists(n.Path))
            Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(n.Path,
                Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs, Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);
        return text;
    }
    public static HaloNote Restore(string path, string text) {
        string p = File.Exists(path) ? UniquePath(System.IO.Path.GetFileNameWithoutExtension(path)) : path;
        File.WriteAllText(p, text.Replace("\r\n", "\n").Replace("\n", "\r\n"), Utf8);
        HaloNote n = Parse(p, text);
        All.Add(n);
        return n;
    }
    // Rename the file to match the title (called when a note is closed / switched away).
    public static void SyncFileName(HaloNote n) {
        if (n.IsNew || string.IsNullOrEmpty(n.Path) || !File.Exists(n.Path)) return;
        string want = Slug(n.Title);
        string cur = System.IO.Path.GetFileNameWithoutExtension(n.Path);
        if (string.Equals(cur, want, StringComparison.OrdinalIgnoreCase) || Regex.IsMatch(cur, "^" + Regex.Escape(want) + @" \d+$", RegexOptions.IgnoreCase)) return;
        string target = UniquePath(n.Title);
        try { File.Move(n.Path, target); n.Path = target; n.FileTime = File.GetLastWriteTimeUtc(target); } catch { }
    }

    // ---- query ----------------------------------------------------------------------
    public static List<HaloNote> Query(string q, string tag, string sort) {
        IEnumerable<HaloNote> src = All;
        if (!string.IsNullOrEmpty(tag)) src = src.Where(n => n.Tags.Contains(tag));
        if (!string.IsNullOrWhiteSpace(q)) {
            string[] words = q.ToLowerInvariant().Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            src = src.Where(n => { string hay = (n.Title + "\n" + n.Body).ToLowerInvariant(); return words.All(w => hay.Contains(w)); });
        }
        IOrderedEnumerable<HaloNote> o = src.OrderByDescending(n => n.Pinned);
        switch (sort) {
            case "created": o = o.ThenByDescending(n => n.Created); break;
            case "title":   o = o.ThenBy(n => n.DisplayTitle, StringComparer.CurrentCultureIgnoreCase); break;
            default:        o = o.ThenByDescending(n => n.Updated); break;
        }
        return o.ToList();
    }
    // Ranked matches for Halo's main search box.
    public static List<HaloNote> Search(string q, int max) {
        string ql = (q ?? "").Trim().ToLowerInvariant();
        List<KeyValuePair<int, HaloNote>> hits = new List<KeyValuePair<int, HaloNote>>();
        if (ql.Length == 0) return new List<HaloNote>();
        string[] words = ql.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
        foreach (HaloNote n in All) {
            if (n.IsNew) continue;
            string t = n.DisplayTitle.ToLowerInvariant(), hay = t + "\n" + n.Body.ToLowerInvariant();
            if (!words.All(w => hay.Contains(w))) continue;
            int s;
            if (t.StartsWith(ql, StringComparison.Ordinal)) s = 0;
            else if (t.Contains(" " + ql) || t.Contains(ql)) s = 1;
            else if (n.Tags.Any(x => x.StartsWith(ql, StringComparison.Ordinal))) s = 2;
            else s = 3;
            hits.Add(new KeyValuePair<int, HaloNote>(s, n));
        }
        return hits.OrderBy(h => h.Key).ThenByDescending(h => h.Value.Pinned).ThenByDescending(h => h.Value.Updated)
                   .Take(max).Select(h => h.Value).ToList();
    }
    public static List<KeyValuePair<string, int>> TagCounts() {
        Dictionary<string, int> d = new Dictionary<string, int>();
        foreach (HaloNote n in All) foreach (string t in n.Tags) { int c; d.TryGetValue(t, out c); d[t] = c + 1; }
        return d.OrderByDescending(kv => kv.Value).ThenBy(kv => kv.Key).ToList();
    }
}

// Small Markdown helpers: plain text, HTML (fragment + full page).
public static class HaloMarkdown {
    public static string ToPlain(string md) {
        if (string.IsNullOrEmpty(md)) return "";
        string s = md.Replace("\r\n", "\n");
        s = Regex.Replace(s, @"(?m)^```.*$", "");
        s = Regex.Replace(s, @"(?m)^\s{0,3}#{1,6}\s*", "");
        s = Regex.Replace(s, @"(?m)^(\s*)[-*+]\s+\[ \]\s+", "$1☐ ");
        s = Regex.Replace(s, @"(?m)^(\s*)[-*+]\s+\[[xX]\]\s+", "$1☑ ");
        s = Regex.Replace(s, @"(?m)^(\s*)[-*+]\s+", "$1• ");
        s = Regex.Replace(s, @"(?m)^>\s?", "");
        s = Regex.Replace(s, @"\[([^\]]+)\]\(([^)]+)\)", "$1 ($2)");
        s = Regex.Replace(s, @"(\*\*|__)(.+?)\1", "$2");
        s = Regex.Replace(s, @"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?!\w)", "$1");
        s = Regex.Replace(s, @"`([^`]+)`", "$1");
        return s;
    }
    // minimal escaping: keeps Czech letters readable in the exported file (page is UTF-8)
    private static string Esc(string s) { return (s ?? "").Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;"); }
    private static string Inline(string s) {
        s = Esc(s);
        s = Regex.Replace(s, @"`([^`]+)`", "<code>$1</code>");
        s = Regex.Replace(s, @"\[([^\]]+)\]\((https?://[^)\s]+)\)", "<a href=\"$2\">$1</a>");
        s = Regex.Replace(s, @"(?<![""=>])(https?://[^\s<]+)", "<a href=\"$1\">$1</a>");
        s = Regex.Replace(s, @"(\*\*|__)(.+?)\1", "<strong>$2</strong>");
        s = Regex.Replace(s, @"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?!\w)", "<em>$1</em>");
        s = Regex.Replace(s, @"(?<![\w&/])#([\p{L}\p{Nd}_][\p{L}\p{Nd}_\-]*)", "<span class=\"tag\">#$1</span>");
        return s;
    }
    public static string ToHtml(string md) {
        StringBuilder o = new StringBuilder();
        string[] lines = (md ?? "").Replace("\r\n", "\n").Split('\n');
        string list = null; bool code = false; StringBuilder para = new StringBuilder();
        Action flushPara = () => { if (para.Length > 0) { o.Append("<p>").Append(para.ToString()).Append("</p>\n"); para.Clear(); } };
        Action closeList = () => { if (list != null) { o.Append("</").Append(list).Append(">\n"); list = null; } };
        foreach (string raw in lines) {
            string line = raw.TrimEnd();
            if (line.TrimStart().StartsWith("```", StringComparison.Ordinal)) {
                flushPara(); closeList();
                o.Append(code ? "</code></pre>\n" : "<pre><code>"); code = !code; continue;
            }
            if (code) { o.Append(Esc(raw)).Append('\n'); continue; }
            Match m;
            if (line.Trim().Length == 0) { flushPara(); closeList(); continue; }
            if ((m = Regex.Match(line, @"^(#{1,6})\s+(.*)$")).Success) {
                flushPara(); closeList(); int lv = m.Groups[1].Length;
                o.Append("<h").Append(lv).Append('>').Append(Inline(m.Groups[2].Value)).Append("</h").Append(lv).Append(">\n"); continue;
            }
            if (Regex.IsMatch(line, @"^\s*([-*_])(\s*\1){2,}\s*$")) { flushPara(); closeList(); o.Append("<hr>\n"); continue; }
            if ((m = Regex.Match(line, @"^\s*[-*+]\s+\[([ xX])\]\s+(.*)$")).Success) {
                flushPara(); if (list != "ul") { closeList(); o.Append("<ul class=\"tasks\">\n"); list = "ul"; }
                bool done = m.Groups[1].Value != " ";
                o.Append("<li class=\"task").Append(done ? " done" : "").Append("\"><span class=\"box\">").Append(done ? "☑" : "☐").Append("</span> ").Append(Inline(m.Groups[2].Value)).Append("</li>\n"); continue;
            }
            if ((m = Regex.Match(line, @"^\s*[-*+]\s+(.*)$")).Success) {
                flushPara(); if (list != "ul") { closeList(); o.Append("<ul>\n"); list = "ul"; }
                o.Append("<li>").Append(Inline(m.Groups[1].Value)).Append("</li>\n"); continue;
            }
            if ((m = Regex.Match(line, @"^\s*\d+[.)]\s+(.*)$")).Success) {
                flushPara(); if (list != "ol") { closeList(); o.Append("<ol>\n"); list = "ol"; }
                o.Append("<li>").Append(Inline(m.Groups[1].Value)).Append("</li>\n"); continue;
            }
            if ((m = Regex.Match(line, @"^>\s?(.*)$")).Success) {
                flushPara(); closeList(); o.Append("<blockquote>").Append(Inline(m.Groups[1].Value)).Append("</blockquote>\n"); continue;
            }
            closeList();
            if (para.Length > 0) para.Append("<br>");
            para.Append(Inline(line));
        }
        flushPara(); closeList();
        if (code) o.Append("</code></pre>\n");
        return o.ToString();
    }
    public static string ToHtmlPage(string title, string md, string meta) {
        return "<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n" +
            "<title>" + Esc(title) + "</title>\n<style>\n" +
            ":root{color-scheme:light dark;--fg:#1d1d1f;--sub:#6e6e73;--bg:#ffffff;--line:#e5e5ea;--accent:#0a6be8;--code:#f2f2f5}\n" +
            "@media (prefers-color-scheme:dark){:root{--fg:#f5f5f7;--sub:#9d9da4;--bg:#1c1c1e;--line:#38383a;--accent:#4b9bff;--code:#2c2c2e}}\n" +
            "body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.6 'Segoe UI Variable Text','Segoe UI',system-ui,sans-serif}\n" +
            "main{max-width:720px;margin:0 auto;padding:48px 24px 72px}\nh1.title{font-size:32px;line-height:1.2;margin:0 0 6px}\n" +
            ".meta{color:var(--sub);font-size:13px;margin-bottom:28px;padding-bottom:18px;border-bottom:1px solid var(--line)}\n" +
            "a{color:var(--accent)}code{background:var(--code);padding:1px 5px;border-radius:5px;font-family:Consolas,monospace;font-size:.92em}\n" +
            "pre{background:var(--code);padding:14px 16px;border-radius:10px;overflow:auto}pre code{background:none;padding:0}\n" +
            "blockquote{margin:0;padding:2px 0 2px 14px;border-left:3px solid var(--line);color:var(--sub)}\n" +
            "ul.tasks{list-style:none;padding-left:4px}li.done{color:var(--sub);text-decoration:line-through}.box{font-size:1.1em}\n" +
            ".tag{color:var(--accent);font-weight:600}hr{border:0;border-top:1px solid var(--line);margin:24px 0}\n" +
            "</style></head><body><main>\n<h1 class=\"title\">" + Esc(title) + "</h1>\n<div class=\"meta\">" + Esc(meta) + "</div>\n" +
            ToHtml(md) + "</main></body></html>\n";
    }
}

// Clipboard: plain text + rich HTML in one go (pastes formatted into Word / Outlook / Gmail).
public static class HaloClip {
    public static void SetText(string plain) { SetRich(null, plain); }
    public static void SetRich(string htmlFragment, string plain) {
        System.Windows.DataObject d = new System.Windows.DataObject();
        d.SetData(System.Windows.DataFormats.UnicodeText, plain ?? "");
        if (htmlFragment != null) d.SetData(System.Windows.DataFormats.Html, CfHtml(htmlFragment));
        for (int i = 0; i < 6; i++) {
            try { System.Windows.Clipboard.SetDataObject(d, true); return; }
            catch (COMException) { System.Threading.Thread.Sleep(25); }
        }
    }
    // CF_HTML needs byte offsets in a small header.
    private static string CfHtml(string fragment) {
        const string header = "Version:0.9\r\nStartHTML:{0:D10}\r\nEndHTML:{1:D10}\r\nStartFragment:{2:D10}\r\nEndFragment:{3:D10}\r\n";
        string pre = "<html><body><!--StartFragment-->", post = "<!--EndFragment--></body></html>";
        int hl = string.Format(header, 0, 0, 0, 0).Length;
        int sh = hl, sf = sh + Encoding.UTF8.GetByteCount(pre), ef = sf + Encoding.UTF8.GetByteCount(fragment), eh = ef + Encoding.UTF8.GetByteCount(post);
        return string.Format(header, sh, eh, sf, ef) + pre + fragment + post;
    }
}

// Windows share sheet for classic (Win32) windows.
[ComImport, Guid("3A3DCD6C-3EAB-43DC-BCDE-45671CE800C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IHaloDataTransferManagerInterop {
    IntPtr GetForWindow([In] IntPtr appWindow, [In] ref Guid riid);
    void ShowShareUIForWindow(IntPtr appWindow);
}
public static class HaloShareInterop {
    private static readonly Guid IID_DTM = new Guid("a5caee9b-8708-49d1-8d36-67d25a8da00c");
    public static IntPtr GetForWindow(object factory, IntPtr hwnd) { Guid g = IID_DTM; return ((IHaloDataTransferManagerInterop)factory).GetForWindow(hwnd, ref g); }
    public static void Show(object factory, IntPtr hwnd) { ((IHaloDataTransferManagerInterop)factory).ShowShareUIForWindow(hwnd); }
}

// Win11 Mica backdrop + dark title bar for the notes window.
public static class HaloDwm {
    [StructLayout(LayoutKind.Sequential)] private struct MARGINS { public int L, R, T, B; }
    [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
    [DllImport("dwmapi.dll")] private static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref MARGINS m);
    public static bool Apply(IntPtr hwnd, bool dark) {
        int d = dark ? 1 : 0;
        DwmSetWindowAttribute(hwnd, 20, ref d, 4);                 // DWMWA_USE_IMMERSIVE_DARK_MODE
        int backdrop = 2;                                          // DWMSBT_MAINWINDOW (Mica)
        int hr = DwmSetWindowAttribute(hwnd, 38, ref backdrop, 4); // DWMWA_SYSTEMBACKDROP_TYPE
        if (hr != 0) return false;
        MARGINS m = new MARGINS(); m.L = m.R = m.T = m.B = -1;
        return DwmExtendFrameIntoClientArea(hwnd, ref m) == 0;
    }
}
'@
}

# ============================================================================
#  Store bootstrap
# ============================================================================
$script:NotesLoaded = $false
$script:NotesLastScan = [datetime]::MinValue
function Get-NotesFolder {
    $f = [string]$script:Config.NotesFolder
    if ([string]::IsNullOrWhiteSpace($f)) { $f = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Halo Notes' }
    return [Environment]::ExpandEnvironmentVariables($f)
}
function Ensure-Notes {
    if (-not $script:NotesLoaded) {
        try { [HaloNotes]::Load((Get-NotesFolder)) } catch {}
        $script:NotesLoaded = $true
        $script:NotesLastScan = Get-Date
    } elseif (((Get-Date) - $script:NotesLastScan).TotalSeconds -gt 4) {
        try { [void][HaloNotes]::Rescan() } catch {}
        $script:NotesLastScan = Get-Date
    }
}

# ---- Note icon (Apple-Notes-like yellow card), drawn once per size ---------------
$script:NoteIcons = @{}
function Get-NoteIcon([int]$px, [string]$kind = 'note') {
    $key = "$kind|$px"
    if ($script:NoteIcons.ContainsKey($key)) { return $script:NoteIcons[$key] }
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $s = [double]$px; $r = $s * 0.22
    $grad = New-Object System.Windows.Media.LinearGradientBrush ([System.Windows.Media.Color]::FromRgb(255, 214, 102)), ([System.Windows.Media.Color]::FromRgb(247, 178, 30)), 90
    $rect = New-Object System.Windows.Rect ($s * 0.06), ($s * 0.06), ($s * 0.88), ($s * 0.88)
    $dc.DrawRoundedRectangle($grad, $null, $rect, $r, $r)
    $white = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromArgb(245, 255, 255, 255))
    if ($kind -eq 'new') {
        $pen = New-Object System.Windows.Media.Pen $white, ($s * 0.1); $pen.StartLineCap = 'Round'; $pen.EndLineCap = 'Round'
        $dc.DrawLine($pen, (New-Object System.Windows.Point ($s * 0.5), ($s * 0.3)), (New-Object System.Windows.Point ($s * 0.5), ($s * 0.7)))
        $dc.DrawLine($pen, (New-Object System.Windows.Point ($s * 0.3), ($s * 0.5)), (New-Object System.Windows.Point ($s * 0.7), ($s * 0.5)))
    } else {
        $pen = New-Object System.Windows.Media.Pen $white, ($s * 0.075); $pen.StartLineCap = 'Round'; $pen.EndLineCap = 'Round'
        foreach ($y in 0.34, 0.5, 0.66) {
            $x2 = if ($y -eq 0.66) { 0.56 } else { 0.72 }
            $dc.DrawLine($pen, (New-Object System.Windows.Point ($s * 0.28), ($s * $y)), (New-Object System.Windows.Point ($s * $x2), ($s * $y)))
        }
    }
    $dc.Close()
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $px, $px, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv); $rtb.Freeze()
    $script:NoteIcons[$key] = $rtb
    return $rtb
}

# ============================================================================
#  Halo search integration (result rows + preview)
# ============================================================================
function New-NoteResult($n) {
    $it = New-Object SpotItem
    $it.Kind = 'note'; $it.Name = $n.DisplayTitle; $it.Target = $n.Path
    $sub = "Note  $([char]0x00B7)  $($n.UpdatedText)"
    if ($n.Pinned) { $sub += "  $([char]0x00B7)  Pinned" }
    if ($n.TagsText) { $sub += "  $([char]0x00B7)  $($n.TagsText)" }
    $it.Subtitle = $sub
    $it.Icon = Get-NoteIcon $script:RowIconPx
    return $it
}
function New-NoteNewResult([string]$text) {
    $it = New-Object SpotItem
    $it.Kind = if ($text) { 'note-new' } else { 'note-blank' }   # blank = just opens the editor
    $it.Target = $text
    if ($text) { $it.Name = "New note: $text"; $it.Subtitle = 'Enter to save  ' + [char]0x00B7 + '  Ctrl+Enter to save and open' }
    else       { $it.Name = 'New note'; $it.Subtitle = 'Open a blank note in Halo Notes' }
    $it.Icon = Get-NoteIcon $script:RowIconPx 'new'
    return $it
}
function New-NotesOpenResult {
    $it = New-Object SpotItem
    $it.Kind = 'notes-open'; $it.Name = 'Halo Notes'; $it.Target = ''
    Ensure-Notes
    $it.Subtitle = "$([HaloNotes]::All.Count) notes  $([char]0x00B7)  Ctrl+Alt+N"
    $it.Icon = Get-NoteIcon $script:RowIconPx
    return $it
}
# Commands: "n <text>" quick note, "notes" list, "#tag" filter. Returns $null when not a notes command.
function Get-NoteCommandResults([string]$q) {
    $m = [regex]::Match($q, '^(?:n|note|pozn[aá]mka)\s+(.+)$', 'IgnoreCase')
    if ($m.Success) { return ,@((New-NoteNewResult $m.Groups[1].Value.Trim()), (New-NotesOpenResult)) }
    if ($q -match '^(?:n|notes?|pozn[aá]mky)$') {
        Ensure-Notes
        $list = @((New-NoteNewResult ''), (New-NotesOpenResult))
        foreach ($n in ([HaloNotes]::Query('', $null, 'updated') | Select-Object -First 40)) { if (-not $n.IsNew) { $list += (New-NoteResult $n) } }
        return ,$list
    }
    $t = [regex]::Match($q, '^#([\p{L}\p{Nd}_][\p{L}\p{Nd}_\-]*)$')
    if ($t.Success) {
        Ensure-Notes
        $list = @()
        foreach ($n in [HaloNotes]::Query('', $t.Groups[1].Value.ToLower(), 'updated')) { if (-not $n.IsNew) { $list += (New-NoteResult $n) } }
        if ($list.Count -gt 0) { return ,$list }
    }
    return $null
}
function Get-NoteSearchResults([string]$q) {
    if ($q.Length -lt 2) { return @() }
    Ensure-Notes
    $list = @()
    foreach ($n in [HaloNotes]::Search($q, 3)) { $list += (New-NoteResult $n) }
    return $list          # unrolled: no matches = no rows (never an empty-array row)
}
# "Edited 5 min ago" / "Edited Tuesday" / "Edited just now"
function Get-EditedText($n) { $u = $n.UpdatedText; if ($u -eq 'Just now' -or $u -eq 'Yesterday') { return $u.ToLower() } else { return $u } }
function Find-NoteByPath([string]$path) {
    foreach ($n in [HaloNotes]::All) { if ($n.Path -eq $path) { return $n } }
    return $null
}
function Show-NotePreview($it) {
    $script:PvVisual.Visibility = 'Collapsed'
    switch ($it.Kind) {
        { $_ -in 'note-new', 'note-blank' } {
            $script:PvTitle.Text = 'New note'
            $script:PvBody.Text  = if ($it.Target) { $it.Target } else { 'A blank note opens in Halo Notes.' }
            Set-PvMeta @([MetaRow]::new('Enter', $(if ($it.Target) { 'Save to Notes' } else { 'Open the editor' })),
                         [MetaRow]::new('Ctrl+Enter', $(if ($it.Target) { 'Save and open in Notes' } else { '' })),
                         [MetaRow]::new('Folder', (Get-NotesFolder)))
        }
        'notes-open' {
            $script:PvTitle.Text = 'Halo Notes'
            $script:PvBody.Text  = "Write, sort, export and share notes.`n`nIn this search box:`n  n <text>   quick note`n  notes        all notes`n  #tag         notes with a tag"
            Set-PvMeta @([MetaRow]::new('Notes', "$([HaloNotes]::All.Count)"), [MetaRow]::new('Folder', (Get-NotesFolder)), [MetaRow]::new('Shortcut', 'Ctrl+Alt+N'))
        }
        default {
            $n = Find-NoteByPath $it.Target
            if (-not $n) { $script:PvTitle.Text = $it.Name; return }
            $script:PvTitle.Text = $n.DisplayTitle
            $script:PvSub.Text   = "Edited $(Get-EditedText $n)"
            $txt = [HaloMarkdown]::ToPlain($n.Body)
            if ($txt.Length -gt 1400) { $txt = $txt.Substring(0, 1400) + [char]0x2026 }
            $script:PvBody.Text = if ($txt) { $txt } else { 'No additional text' }
            Set-PvMeta @([MetaRow]::new('Tags', $n.TagsText), [MetaRow]::new('Words', "$($n.Words)"),
                         [MetaRow]::new('Created', $n.Created.ToString('d MMM yyyy, HH:mm', $script:EnUS)),
                         [MetaRow]::new('Enter', 'Open in Notes'), [MetaRow]::new('Ctrl+Shift+C', 'Copy text'))
        }
    }
}
# Quick capture: save, flash a confirmation row, close.
function Save-QuickNote([string]$text, [bool]$open) {
    Ensure-Notes
    $n = [HaloNotes]::Create($text, '', $true)
    if ($open) { Hide-Spotlight; Show-Notes -Path $n.Path; return }
    $ok = New-Object SpotItem
    $ok.Kind = 'info'; $ok.Name = "Saved to Notes  " + [char]0x2713; $ok.Subtitle = $n.DisplayTitle
    $ok.Icon = Get-NoteIcon $script:RowIconPx
    $script:InUpdate = $true
    try { $script:Results.ItemsSource = @($ok); $script:Results.SelectedIndex = 0 } finally { $script:InUpdate = $false }
    $script:PvItem = $null; Update-ResultsLayout 1; $script:Ghost.Visibility = 'Collapsed'; Update-Preview
    $script:QuickCloseTimer.Stop(); $script:QuickCloseTimer.Start()
}
$script:QuickCloseTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:QuickCloseTimer.Interval = [TimeSpan]::FromMilliseconds(650)
$script:QuickCloseTimer.Add_Tick({ $script:QuickCloseTimer.Stop(); try { Hide-Spotlight } catch {} })

# ============================================================================
#  Copy / export / share / print
# ============================================================================
function Get-NoteMeta($n) {
    $m = "Created $($n.Created.ToString('d MMMM yyyy, HH:mm', $script:EnUS))  ·  Edited $($n.Updated.ToString('d MMMM yyyy, HH:mm', $script:EnUS))"
    if ($n.TagsText) { $m += "  ·  $($n.TagsText)" }
    return $m
}
function Copy-Note($n, [string]$how = 'text') {
    if (-not $n) { return }
    switch ($how) {
        'markdown' { [HaloClip]::SetText(("# " + $n.DisplayTitle + "`r`n`r`n" + $n.Body)); Set-NotesStatus 'Copied as Markdown' }
        'html'     {
            $frag = "<h2>" + ($n.DisplayTitle.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;")) + "</h2>" + [HaloMarkdown]::ToHtml($n.Body)
            [HaloClip]::SetRich($frag, ($n.DisplayTitle + "`r`n`r`n" + [HaloMarkdown]::ToPlain($n.Body)))
            Set-NotesStatus 'Copied with formatting  -  paste into Word, Outlook or Gmail'
        }
        default    { [HaloClip]::SetText(($n.DisplayTitle + "`r`n`r`n" + [HaloMarkdown]::ToPlain($n.Body))); Set-NotesStatus 'Copied to clipboard' }
    }
}
function Get-SafeFileName([string]$t) { return [HaloNotes]::Slug($t) }
function Export-Note($n, [string]$fmt) {
    if (-not $n) { return }
    Save-CurrentNote
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.FileName = Get-SafeFileName $n.DisplayTitle
    $dlg.InitialDirectory = [Environment]::GetFolderPath('Desktop')
    switch ($fmt) {
        'txt'  { $dlg.Filter = 'Plain text (*.txt)|*.txt'; $dlg.DefaultExt = '.txt' }
        'html' { $dlg.Filter = 'Web page (*.html)|*.html'; $dlg.DefaultExt = '.html' }
        default { $dlg.Filter = 'Markdown (*.md)|*.md'; $dlg.DefaultExt = '.md' }
    }
    if (-not $dlg.ShowDialog($script:NotesWin)) { return }
    $enc = New-Object System.Text.UTF8Encoding($false)
    switch ($fmt) {
        'txt'  { [IO.File]::WriteAllText($dlg.FileName, ($n.DisplayTitle + "`r`n`r`n" + ([HaloMarkdown]::ToPlain($n.Body) -replace "`r?`n", "`r`n")), $enc) }
        'html' { [IO.File]::WriteAllText($dlg.FileName, [HaloMarkdown]::ToHtmlPage($n.DisplayTitle, $n.Body, (Get-NoteMeta $n)), $enc) }
        default { [IO.File]::WriteAllText($dlg.FileName, ("# " + $n.DisplayTitle + "`r`n`r`n" + ($n.Body -replace "`r?`n", "`r`n") + "`r`n"), $enc) }
    }
    Set-NotesStatus "Exported to $(Split-Path $dlg.FileName -Leaf)" $dlg.FileName
}
function Export-AllNotes {
    Save-CurrentNote
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.FileName = "Halo Notes $(Get-Date -Format 'yyyy-MM-dd')"
    $dlg.Filter = 'ZIP archive (*.zip)|*.zip'; $dlg.DefaultExt = '.zip'
    $dlg.InitialDirectory = [Environment]::GetFolderPath('Desktop')
    if (-not $dlg.ShowDialog($script:NotesWin)) { return }
    try {
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        if (Test-Path -LiteralPath $dlg.FileName) { Remove-Item -LiteralPath $dlg.FileName -Force }
        $zip = [System.IO.Compression.ZipFile]::Open($dlg.FileName, 'Create')
        try {
            foreach ($n in [HaloNotes]::All) {
                if ($n.IsNew -or -not (Test-Path -LiteralPath $n.Path)) { continue }
                [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $n.Path, (Split-Path $n.Path -Leaf))
            }
        } finally { $zip.Dispose() }
        Set-NotesStatus "Exported $([HaloNotes]::All.Count) notes to $(Split-Path $dlg.FileName -Leaf)" $dlg.FileName
    } catch { Set-NotesStatus "Export failed: $($_.Exception.Message)" }
}
function Print-Note($n) {
    if (-not $n) { return }
    Save-CurrentNote
    $pd = New-Object System.Windows.Controls.PrintDialog
    if (-not $pd.ShowDialog()) { return }
    $doc = New-Object System.Windows.Documents.FlowDocument
    $doc.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe UI'
    $doc.FontSize = 12; $doc.PagePadding = New-Object System.Windows.Thickness 64
    $doc.PageWidth = $pd.PrintableAreaWidth; $doc.PageHeight = $pd.PrintableAreaHeight; $doc.ColumnWidth = $pd.PrintableAreaWidth
    $gray = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(110, 110, 115))
    $p = New-Object System.Windows.Documents.Paragraph (New-Object System.Windows.Documents.Run $n.DisplayTitle)
    $p.FontSize = 24; $p.FontWeight = [System.Windows.FontWeights]::SemiBold; $p.Margin = New-Object System.Windows.Thickness 0, 0, 0, 4
    $doc.Blocks.Add($p)
    $p = New-Object System.Windows.Documents.Paragraph (New-Object System.Windows.Documents.Run (Get-NoteMeta $n))
    $p.FontSize = 10; $p.Foreground = $gray; $p.Margin = New-Object System.Windows.Thickness 0, 0, 0, 18
    $doc.Blocks.Add($p)
    foreach ($line in ([HaloMarkdown]::ToPlain($n.Body) -split "`n")) {
        $raw = $line.TrimEnd()
        $p = New-Object System.Windows.Documents.Paragraph (New-Object System.Windows.Documents.Run $raw)
        $p.Margin = New-Object System.Windows.Thickness 0, 0, 0, 3
        if ($n.Body -match ("(?m)^\s*#{1,3}\s+" + [regex]::Escape($raw) + "\s*$") -and $raw) { $p.FontSize = 15; $p.FontWeight = [System.Windows.FontWeights]::SemiBold; $p.Margin = New-Object System.Windows.Thickness 0, 10, 0, 4 }
        $doc.Blocks.Add($p)
    }
    try {
        $pd.PrintDocument(([System.Windows.Documents.IDocumentPaginatorSource]$doc).DocumentPaginator, $n.DisplayTitle)
        Set-NotesStatus 'Sent to printer (choose "Microsoft Print to PDF" for a PDF)'
    } catch { Set-NotesStatus "Print failed: $($_.Exception.Message)" }
}
function Email-Note($n) {
    if (-not $n) { return }
    $body = $n.DisplayTitle + "`r`n`r`n" + [HaloMarkdown]::ToPlain($n.Body)
    if ($body.Length -gt 1800) { $body = $body.Substring(0, 1800) + "`r`n" + [char]0x2026 }
    $uri = 'mailto:?subject=' + [Uri]::EscapeDataString($n.DisplayTitle) + '&body=' + [Uri]::EscapeDataString($body)
    [HaloLauncher]::Start($uri, $null)
    Set-NotesStatus 'Opened in your mail app'
}

# ---- Windows share sheet (Nearby Share, Mail, Teams, WhatsApp, ...) -------------------
$script:ShareFactory = $null; $script:ShareDtm = $null; $script:SharePayload = $null
function Wait-WinRT($op, [type]$resultType) {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $m = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
    $task = $m.MakeGenericMethod($resultType).Invoke($null, @($op))
    [void]$task.Wait(5000)
    return $task.Result
}
function Share-Note($n, [bool]$asFile) {
    if (-not $n) { return }
    Save-CurrentNote
    try {
        $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($script:NotesWin)).Handle
        if (-not $script:ShareFactory) {
            $dtmType = [Windows.ApplicationModel.DataTransfer.DataTransferManager, Windows.ApplicationModel.DataTransfer, ContentType = WindowsRuntime]
            $script:ShareFactory = [System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeMarshal]::GetActivationFactory($dtmType)
        }
        if (-not $script:ShareDtm) {
            $ptr = [HaloShareInterop]::GetForWindow($script:ShareFactory, $hwnd)
            $script:ShareDtm = [System.Runtime.InteropServices.Marshal]::GetObjectForIUnknown($ptr)
            $handler = [Windows.Foundation.TypedEventHandler[Windows.ApplicationModel.DataTransfer.DataTransferManager, Windows.ApplicationModel.DataTransfer.DataRequestedEventArgs]]{
                param($s, $e)
                try {
                    $p = $script:SharePayload
                    $e.Request.Data.Properties.Title = $p.Title
                    $e.Request.Data.Properties.Description = $p.Description
                    if ($p.File) {
                        $items = New-Object 'System.Collections.Generic.List[Windows.Storage.IStorageItem]'
                        $items.Add($p.File)
                        $e.Request.Data.SetStorageItems($items)
                    } else {
                        $e.Request.Data.SetText($p.Text)
                    }
                } catch {}
            }
            [void]$script:ShareDtm.add_DataRequested($handler)
        }
        $payload = @{ Title = $n.DisplayTitle; Description = 'Note from Halo'; Text = ($n.DisplayTitle + "`r`n`r`n" + [HaloMarkdown]::ToPlain($n.Body)); File = $null }
        if ($asFile) {
            $dir = Join-Path $env:TEMP 'Halo share'; [void](New-Item -ItemType Directory -Force $dir)
            $path = Join-Path $dir ((Get-SafeFileName $n.DisplayTitle) + '.md')
            [IO.File]::WriteAllText($path, ("# " + $n.DisplayTitle + "`r`n`r`n" + ($n.Body -replace "`r?`n", "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
            $sfType = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
            $payload.File = Wait-WinRT ($sfType::GetFileFromPathAsync($path)) $sfType
        }
        $script:SharePayload = $payload
        [HaloShareInterop]::Show($script:ShareFactory, $hwnd)
    } catch {
        Set-NotesStatus "Windows sharing isn't available here - the text was copied instead"
        Copy-Note $n 'text'
    }
}

# ============================================================================
#  Notes window
# ============================================================================
$script:NotesWin = $null
$script:NCur = $null            # note in the editor
$script:NLoading = $false       # true while the editor is being filled programmatically
$script:NDirty = $false
$script:NSort = 'updated'
$script:NTag = $null
$script:NUndo = $null

$script:NTheme = if ($script:IsDark) { @{
    NBg='#FF202020'; NSide='#26000000'; NBorder='#1FFFFFFF'; NHover='#14FFFFFF'; NPress='#0AFFFFFF'; NSel='#3D2C84FF'
    NInput='#12FFFFFF'; NInputFocus='#1AFFFFFF'; NChip='#18FFFFFF'; NMenu='#FF2B2B2E'; NToast='#FF323236'; NEditor='#00000000'
} } else { @{
    NBg='#FFF3F3F3'; NSide='#0C000000'; NBorder='#17000000'; NHover='#0D000000'; NPress='#07000000'; NSel='#2E3A8DFF'
    NInput='#B3FFFFFF'; NInputFocus='#FFFFFFFF'; NChip='#0F000000'; NMenu='#FFFBFBFB'; NToast='#FF2B2B2E'; NEditor='#00000000'
} }

$script:NotesXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Halo Notes" Width="1060" Height="700" MinWidth="760" MinHeight="460"
        WindowStartupLocation="CenterScreen" Background="%NBg%"
        FontFamily="Segoe UI Variable Text, Segoe UI" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>
    <Style x:Key="Tool" TargetType="Button">
      <Setter Property="Foreground" Value="%Text%"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="7" Background="Transparent" Padding="9,6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="%NHover%"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="%NPress%"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.35"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFFFF"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="7" Padding="12,6">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                  <GradientStop Offset="0" Color="%Accent1%"/><GradientStop Offset="1" Color="%Accent2%"/>
                </LinearGradientBrush>
              </Border.Background>
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.9"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.78"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="%Accent1%"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <TextBlock x:Name="T" Text="{TemplateBinding Content}" FontWeight="SemiBold" Foreground="{TemplateBinding Foreground}"/>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="TextDecorations" Value="Underline"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Field" TargetType="TextBox">
      <Setter Property="Foreground" Value="%Text%"/>
      <Setter Property="CaretBrush" Value="%Caret%"/>
      <Setter Property="SelectionBrush" Value="%Accent1%"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="Bd" CornerRadius="8" Background="%NInput%" BorderBrush="%NBorder%" BorderThickness="1">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="%NInputFocus%"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="%Accent1%"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Bare" TargetType="TextBox">
      <Setter Property="Foreground" Value="%Text%"/>
      <Setter Property="CaretBrush" Value="%Caret%"/>
      <Setter Property="SelectionBrush" Value="%Accent1%"/>
      <Setter Property="SelectionOpacity" Value="0.35"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <ScrollViewer x:Name="PART_ContentHost" Background="Transparent" Padding="{TemplateBinding Padding}"/>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="%Sub%"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="Bd" CornerRadius="6" Padding="9,3" Margin="0,0,2,0" Background="Transparent">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="%NHover%"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="%NChip%"/>
                <Setter Property="Foreground" Value="%Text%"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Chip" TargetType="RadioButton">
      <Setter Property="Foreground" Value="%Text%"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="Bd" CornerRadius="11" Padding="10,3,10,4" Margin="0,0,6,6" Background="%NChip%">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="%Accent2%"/>
                <Setter Property="Foreground" Value="#FFFFFFFF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="NoteItem" TargetType="ListBoxItem">
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="Bd" CornerRadius="9" Margin="8,1" Padding="12,9,12,10" Background="Transparent">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="%NHover%"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="%NSel%"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="6"/>
      <Setter Property="MinWidth" Value="6"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True" Orientation="{TemplateBinding Orientation}">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb">
                      <Border CornerRadius="3" Background="%ScrollThumb%" Margin="0,4"/>
                    </ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Menu" TargetType="ContextMenu">
      <Setter Property="OverridesDefaultStyle" Value="True"/>
      <Setter Property="HasDropShadow" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ContextMenu">
            <Border CornerRadius="9" Background="%NMenu%" BorderBrush="%NBorder%" BorderThickness="1" Padding="0,5" Margin="0,0,10,12">
              <Border.Effect><DropShadowEffect BlurRadius="18" ShadowDepth="4" Direction="270" Opacity="0.3"/></Border.Effect>
              <StackPanel IsItemsHost="True"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="MenuItem" TargetType="MenuItem">
      <Setter Property="Foreground" Value="%Text%"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="MenuItem">
            <Border x:Name="Bd" CornerRadius="6" Margin="5,0" Padding="10,6,12,7" Background="Transparent" MinWidth="230">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="26"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <TextBlock Grid.Column="0" Text="{TemplateBinding Tag}" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="14" VerticalAlignment="Center" Foreground="%Sub%"/>
                <ContentPresenter Grid.Column="1" ContentSource="Header" VerticalAlignment="Center"/>
                <TextBlock Grid.Column="2" Text="{TemplateBinding InputGestureText}" Margin="24,0,0,0" FontSize="11.5" VerticalAlignment="Center" Foreground="%Sub%"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="%NHover%"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="MenuSep" TargetType="Separator">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Separator"><Border Height="1" Margin="12,4" Background="%NBorder%"/></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="310" MinWidth="240"/>
      <ColumnDefinition Width="1"/>
      <ColumnDefinition Width="*"/>
    </Grid.ColumnDefinitions>

    <!-- ===== Left: list ===== -->
    <Grid Grid.Column="0" Background="%NSide%">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <Grid Grid.Row="0" Margin="20,16,14,10">
        <StackPanel>
          <TextBlock Text="Notes" FontSize="22" FontWeight="SemiBold" Foreground="%Text%" FontFamily="Segoe UI Variable Display, Segoe UI"/>
          <TextBlock Name="NCount" FontSize="12" Foreground="%Sub%" Margin="1,1,0,0"/>
        </StackPanel>
        <Button Name="BtnNew" Style="{StaticResource Accent}" HorizontalAlignment="Right" VerticalAlignment="Center" ToolTip="New note (Ctrl+N)">
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#xE710;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,1,7,0"/>
            <TextBlock Text="New" FontWeight="SemiBold"/>
          </StackPanel>
        </Button>
      </Grid>
      <Grid Grid.Row="1" Margin="14,0,14,10">
        <TextBox Name="NSearch" Style="{StaticResource Field}" Padding="30,6,10,7" FontSize="13"/>
        <TextBlock Text="&#xE721;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" Foreground="%Sub%"
                   VerticalAlignment="Center" Margin="11,0,0,0" IsHitTestVisible="False"/>
        <TextBlock Name="NSearchHint" Text="Search notes" FontSize="13" Foreground="%Placeholder%"
                   VerticalAlignment="Center" Margin="32,0,0,1" IsHitTestVisible="False"/>
      </Grid>
      <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="14,0,14,8">
        <TextBlock Text="Sort" FontSize="12" Foreground="%Sub%" VerticalAlignment="Center" Margin="2,0,8,1"/>
        <RadioButton Name="SortEdited"  Style="{StaticResource Seg}" GroupName="sort" IsChecked="True" Content="Edited"  FontSize="12"/>
        <RadioButton Name="SortCreated" Style="{StaticResource Seg}" GroupName="sort" Content="Created" FontSize="12"/>
        <RadioButton Name="SortTitle"   Style="{StaticResource Seg}" GroupName="sort" Content="A–Z"     FontSize="12"/>
      </StackPanel>
      <WrapPanel Grid.Row="3" Name="TagBar" Margin="14,0,8,4"/>
      <Grid Grid.Row="4">
        <ListBox Name="NList" Background="Transparent" BorderThickness="0" Padding="0,2,0,8"
                 ItemContainerStyle="{StaticResource NoteItem}"
                 ScrollViewer.HorizontalScrollBarVisibility="Disabled" ScrollViewer.CanContentScroll="False"
                 VirtualizingStackPanel.IsVirtualizing="True">
          <ListBox.Template>
            <ControlTemplate TargetType="ListBox">
              <ScrollViewer Focusable="False" Padding="{TemplateBinding Padding}"><ItemsPresenter/></ScrollViewer>
            </ControlTemplate>
          </ListBox.Template>
          <ListBox.ItemTemplate>
            <DataTemplate>
              <StackPanel>
                <Grid>
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                  <TextBlock Text="{Binding DisplayTitle}" FontSize="13.5" FontWeight="SemiBold" Foreground="%Text%" TextTrimming="CharacterEllipsis"/>
                  <StackPanel Grid.Column="1" Orientation="Horizontal" Margin="8,0,0,0">
                    <TextBlock Text="{Binding PinGlyph}" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11" Foreground="%Accent1%" VerticalAlignment="Center" Margin="0,1,5,0"/>
                    <TextBlock Text="{Binding UpdatedText}" FontSize="11.5" Foreground="%Sub%" VerticalAlignment="Center"/>
                  </StackPanel>
                </Grid>
                <TextBlock Text="{Binding Snippet}" FontSize="12" Foreground="%Sub%" TextWrapping="Wrap" TextTrimming="CharacterEllipsis"
                           MaxHeight="34" Margin="0,3,0,0" LineHeight="16"/>
                <TextBlock x:Name="Tg" Text="{Binding TagsText}" FontSize="11.5" Foreground="%Accent1%" Margin="0,4,0,0" TextTrimming="CharacterEllipsis"/>
              </StackPanel>
              <DataTemplate.Triggers>
                <DataTrigger Binding="{Binding TagsText}" Value=""><Setter TargetName="Tg" Property="Visibility" Value="Collapsed"/></DataTrigger>
              </DataTemplate.Triggers>
            </DataTemplate>
          </ListBox.ItemTemplate>
        </ListBox>
        <TextBlock Name="NListEmpty" Text="No notes yet" FontSize="13" Foreground="%Sub%" HorizontalAlignment="Center"
                   VerticalAlignment="Top" Margin="0,40,0,0" Visibility="Collapsed" TextAlignment="Center"/>
      </Grid>
      <Border Grid.Row="5" Name="Toast" Margin="12,0,12,12" CornerRadius="9" Background="%NToast%" Padding="14,9" Visibility="Collapsed">
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <TextBlock Name="ToastText" Foreground="#FFF5F5F7" FontSize="12.5" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
          <Button Name="ToastUndo" Grid.Column="1" Style="{StaticResource Link}" Content="Undo" Margin="12,0,0,0" Foreground="#FF6FB1FF"/>
        </Grid>
      </Border>
    </Grid>

    <Border Grid.Column="1" Background="%NBorder%"/>

    <!-- ===== Right: editor ===== -->
    <Grid Grid.Column="2">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <DockPanel Grid.Row="0" Margin="18,10,14,0" LastChildFill="False">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" Name="Toolbar">
          <Button Name="BtnView"   Style="{StaticResource Tool}" ToolTip="Preview (Ctrl+Shift+V)"><TextBlock Name="ViewGlyph" Text="&#xE890;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="15"/></Button>
          <Button Name="BtnPin"    Style="{StaticResource Tool}" ToolTip="Pin to top (Ctrl+P)"><TextBlock Name="PinGlyph" Text="&#xE718;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="15"/></Button>
          <Button Name="BtnCopy"   Style="{StaticResource Tool}" ToolTip="Copy">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8C8;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="15"/><TextBlock Text="&#xE70D;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="8" Margin="4,3,0,0" Foreground="%Sub%"/></StackPanel>
          </Button>
          <Button Name="BtnShare"  Style="{StaticResource Tool}" ToolTip="Share">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72D;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="15"/><TextBlock Text="&#xE70D;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="8" Margin="4,3,0,0" Foreground="%Sub%"/></StackPanel>
          </Button>
          <Button Name="BtnExport" Style="{StaticResource Tool}" ToolTip="Export">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xEDE1;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="15"/><TextBlock Text="&#xE70D;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="8" Margin="4,3,0,0" Foreground="%Sub%"/></StackPanel>
          </Button>
          <Border Width="1" Height="18" Background="%NBorder%" Margin="6,0"/>
          <Button Name="BtnDelete" Style="{StaticResource Tool}" ToolTip="Move to Recycle Bin (Ctrl+Delete)"><TextBlock Text="&#xE74D;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="15"/></Button>
          <Button Name="BtnMore"   Style="{StaticResource Tool}" ToolTip="More"><TextBlock Text="&#xE712;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="15"/></Button>
        </StackPanel>
        <TextBlock Name="EdCrumb" DockPanel.Dock="Left" FontSize="12" Foreground="%Sub%" VerticalAlignment="Center"/>
      </DockPanel>

      <Grid Grid.Row="1" Name="EditorPane" MaxWidth="820" Margin="44,10,44,0">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <Grid Grid.Row="0">
          <TextBox Name="EdTitle" Style="{StaticResource Bare}" FontSize="28" FontWeight="SemiBold"
                   FontFamily="Segoe UI Variable Display, Segoe UI" TextWrapping="Wrap" AcceptsReturn="False"/>
          <TextBlock Name="EdTitleHint" Text="Title" FontSize="28" FontWeight="SemiBold" FontFamily="Segoe UI Variable Display, Segoe UI"
                     Foreground="%Placeholder%" IsHitTestVisible="False" Margin="2,0,0,0"/>
        </Grid>
        <TextBlock Grid.Row="1" Name="EdMeta" FontSize="12" Foreground="%Sub%" Margin="2,4,0,14" TextTrimming="CharacterEllipsis"/>
        <Grid Grid.Row="2">
          <TextBox Name="EdBody" Style="{StaticResource Bare}" FontSize="15" AcceptsReturn="True" AcceptsTab="True"
                   TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Padding="0,0,8,24"/>
          <FlowDocumentScrollViewer Name="EdPreview" Visibility="Collapsed" IsToolBarVisible="False" Focusable="False"
                                    VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Margin="-2,0,0,0"/>
          <TextBlock Name="EdBodyHint" FontSize="15" Foreground="%Placeholder%" IsHitTestVisible="False" Margin="2,0,0,0" TextWrapping="Wrap"
                     Text="Start writing…  #tags organise notes,  - lists continue on Enter,  Ctrl+L adds a checkbox"/>
        </Grid>
      </Grid>

      <StackPanel Grid.Row="1" Name="EmptyPane" VerticalAlignment="Center" HorizontalAlignment="Center" Visibility="Collapsed">
        <Image Name="EmptyIcon" Width="64" Height="64" Margin="0,0,0,14"/>
        <TextBlock Text="No note selected" FontSize="18" FontWeight="SemiBold" Foreground="%Text%" HorizontalAlignment="Center"/>
        <TextBlock Text="Pick a note on the left or start a new one." FontSize="13" Foreground="%Sub%" HorizontalAlignment="Center" Margin="0,4,0,16"/>
        <Button Name="BtnNew2" Style="{StaticResource Accent}" HorizontalAlignment="Center" Content="New note"/>
      </StackPanel>

      <DockPanel Grid.Row="2" Margin="20,6,18,10">
        <TextBlock Name="NStats" DockPanel.Dock="Right" FontSize="11.5" Foreground="%Sub%" VerticalAlignment="Center"/>
        <StackPanel Orientation="Horizontal">
          <TextBlock Name="NStatus" FontSize="11.5" Foreground="%Sub%" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
          <Button Name="NStatusShow" Style="{StaticResource Link}" Content="Show in folder" FontSize="11.5" Margin="10,0,0,0" Visibility="Collapsed"/>
        </StackPanel>
      </DockPanel>
    </Grid>
  </Grid>
</Window>
'@

function New-NotesMenu([object[]]$items) {
    $cm = New-Object System.Windows.Controls.ContextMenu
    $cm.Style = $script:NotesWin.FindResource('Menu')
    foreach ($i in $items) {
        if ($i -eq '-') { $sep = New-Object System.Windows.Controls.Separator; $sep.Style = $script:NotesWin.FindResource('MenuSep'); [void]$cm.Items.Add($sep); continue }
        $mi = New-Object System.Windows.Controls.MenuItem
        $mi.Style = $script:NotesWin.FindResource('MenuItem')
        $mi.Header = $i.Text; $mi.Tag = $i.Glyph
        if ($i.Keys) { $mi.InputGestureText = $i.Keys }
        $mi.Add_Click($i.Do)
        [void]$cm.Items.Add($mi)
    }
    return $cm
}
function Open-Menu($button, $menu) {
    $menu.PlacementTarget = $button
    $menu.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Bottom
    $menu.HorizontalOffset = -150
    $menu.IsOpen = $true
}

$script:NStatusTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:NStatusTimer.Interval = [TimeSpan]::FromSeconds(6)
$script:NStatusTimer.Add_Tick({ $script:NStatusTimer.Stop(); try { $script:NW.NStatusShow.Visibility = 'Collapsed'; Update-NotesStats } catch {} })
function Set-NotesStatus([string]$text, [string]$showPath = $null) {
    if (-not $script:NotesWin) { return }
    $script:NW.NStatus.Text = $text
    $script:NStatusPath = $showPath
    $script:NW.NStatusShow.Visibility = if ($showPath) { 'Visible' } else { 'Collapsed' }
    $script:NStatusTimer.Stop(); $script:NStatusTimer.Start()
}
function Update-NotesStats {
    $w = $script:NW
    if (-not $script:NCur) { $w.NStats.Text = ''; $w.NStatus.Text = ''; return }
    $n = $script:NCur
    $chars = ($n.Title + $n.Body).Length
    $w.NStats.Text = "$($n.Words) words  $([char]0x00B7)  $chars characters"
    if (-not $script:NStatusTimer.IsEnabled) {
        $w.NStatus.Text = if ($script:NDirty) { 'Editing' + [char]0x2026 } elseif ($n.IsNew) { 'Not saved yet' } else { 'Saved' }
    }
    $w.EdMeta.Text = "Created $($n.Created.ToString('d MMMM yyyy, HH:mm', $script:EnUS))" + $(if ($n.TagsText) { "   $([char]0x00B7)   $($n.TagsText)" } else { '' })
    $w.EdCrumb.Text = if ($n.IsNew) { 'New note' } else { "Edited $(Get-EditedText $n)" }
    $w.PinGlyph.Text = if ($n.Pinned) { [string][char]0xE77A } else { [string][char]0xE718 }
    $w.BtnPin.ToolTip = if ($n.Pinned) { 'Unpin (Ctrl+P)' } else { 'Pin to top (Ctrl+P)' }
}

# ---- list ----------------------------------------------------------------------------
function Refresh-NoteList([object]$select = $null) {
    $w = $script:NW
    $keep = if ($select) { $select } else { $script:NCur }
    $list = [HaloNotes]::Query($w.NSearch.Text, $script:NTag, $script:NSort)
    $script:NListBusy = $true
    try {
        $w.NList.ItemsSource = $list
        if ($keep -and $list.Contains($keep)) { $w.NList.SelectedItem = $keep; $w.NList.ScrollIntoView($keep) }
    } finally { $script:NListBusy = $false }
    $total = @([HaloNotes]::All | Where-Object { -not $_.IsNew }).Count
    $w.NCount.Text = if ($list.Count -ne $total) { "$($list.Count) of $total notes" } else { "$total notes" }
    $w.NListEmpty.Text = if ($total -eq 0) { "No notes yet.`nPress Ctrl+N or type  n <text>  in Halo." } else { 'Nothing matches.' }
    $w.NListEmpty.Visibility = if ($list.Count -eq 0) { 'Visible' } else { 'Collapsed' }
}
function Refresh-TagBar {
    $w = $script:NW
    $w.TagBar.Children.Clear()
    $tags = [HaloNotes]::TagCounts()
    if ($tags.Count -eq 0) { $w.TagBar.Visibility = 'Collapsed'; $script:NTag = $null; return }
    $w.TagBar.Visibility = 'Visible'
    $mk = {
        param($label, $tag)
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $script:NotesWin.FindResource('Chip'); $rb.GroupName = 'tags'; $rb.Content = $label; $rb.Tag = $tag; $rb.FontSize = 12
        $rb.IsChecked = ($script:NTag -eq $tag)
        $rb.Add_Checked({ param($s, $e) $script:NTag = $s.Tag; Refresh-NoteList })
        [void]$script:NW.TagBar.Children.Add($rb)
    }
    if ($script:NTag -and -not ($tags | Where-Object { $_.Key -eq $script:NTag })) { $script:NTag = $null }
    & $mk 'All' $null
    foreach ($t in ($tags | Select-Object -First 12)) { & $mk "#$($t.Key)  $($t.Value)" $t.Key }
}

# ---- editor ---------------------------------------------------------------------------
$script:NSaveTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:NSaveTimer.Interval = [TimeSpan]::FromMilliseconds(600)
$script:NSaveTimer.Add_Tick({ $script:NSaveTimer.Stop(); Save-CurrentNote })
function Save-CurrentNote {
    $script:NSaveTimer.Stop()
    $n = $script:NCur
    if (-not $n -or -not $script:NDirty) { return }
    try {
        if ($n.IsNew -and -not $n.Title.Trim() -and -not $n.Body.Trim()) { $script:NDirty = $false; return }  # nothing to save yet
        $n.Updated = Get-Date
        [HaloNotes]::Save($n)
        $script:NDirty = $false
        Update-NotesStats
    } catch { Set-NotesStatus "Couldn't save: $($_.Exception.Message)" }
}
# Leave the current note: save it, give it a file name matching its title, drop it if empty.
function Close-CurrentNote {
    $n = $script:NCur
    if (-not $n) { return }
    Save-CurrentNote
    if ($n.IsNew -and -not $n.Title.Trim() -and -not $n.Body.Trim()) { [void][HaloNotes]::All.Remove($n) }
    else { try { [HaloNotes]::SyncFileName($n) } catch {} }
    $script:NCur = $null
}
function Load-NoteIntoEditor($n) {
    $w = $script:NW
    $script:NLoading = $true
    try {
        $script:NCur = $n
        $has = [bool]$n
        $w.EditorPane.Visibility = if ($has) { 'Visible' } else { 'Collapsed' }
        $w.EmptyPane.Visibility  = if ($has) { 'Collapsed' } else { 'Visible' }
        foreach ($b in 'BtnView', 'BtnPin', 'BtnCopy', 'BtnShare', 'BtnExport', 'BtnDelete', 'BtnMore') { $w.$b.IsEnabled = $has }
        if ($has) {
            $w.EdTitle.Text = $n.Title; $w.EdBody.Text = $n.Body
            $w.EdTitle.CaretIndex = $w.EdTitle.Text.Length
            $w.EdBody.ScrollToHome()
        } else { $w.EdTitle.Text = ''; $w.EdBody.Text = '' }
        Update-EditorHints
        $script:NDirty = $false
        Update-NotesStats
        Set-PreviewMode $script:NPreview
    } finally { $script:NLoading = $false }
}
function Update-EditorHints {
    $w = $script:NW
    $w.EdTitleHint.Visibility = if ($w.EdTitle.Text) { 'Collapsed' } else { 'Visible' }
    $w.EdBodyHint.Visibility  = if ($w.EdBody.Text -or $script:NPreview) { 'Collapsed' } else { 'Visible' }
}
function New-NoteInWindow([string]$title = '', [string]$body = '') {
    Close-CurrentNote
    $n = [HaloNotes]::Create($title, $body, $false)
    if ($title -or $body) { [HaloNotes]::Save($n) }
    $script:NW.NSearch.Text = ''; $script:NTag = $null
    Refresh-TagBar
    Refresh-NoteList $n
    Load-NoteIntoEditor $n
    if ($title) { $script:NW.EdBody.Focus() | Out-Null } else { $script:NW.EdTitle.Focus() | Out-Null }
}
function Toggle-NotePin($n) {
    if (-not $n) { return }
    $n.Pinned = -not $n.Pinned
    if (-not $n.IsNew -or $n.Title -or $n.Body) { [HaloNotes]::Save($n) }
    if ($script:NotesWin) { Refresh-NoteList; Update-NotesStats }
}
function Duplicate-CurrentNote {
    $n = $script:NCur; if (-not $n) { return }
    Save-CurrentNote
    $d = [HaloNotes]::Duplicate($n)
    Close-CurrentNote
    Refresh-NoteList $d; Load-NoteIntoEditor $d
    Set-NotesStatus 'Duplicated'
}
$script:ToastTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ToastTimer.Interval = [TimeSpan]::FromSeconds(8)
$script:ToastTimer.Add_Tick({ $script:ToastTimer.Stop(); try { $script:NW.Toast.Visibility = 'Collapsed'; $script:NUndo = $null } catch {} })
function Delete-CurrentNote {
    $n = $script:NCur; if (-not $n) { return }
    $script:NSaveTimer.Stop()
    $list = @($script:NW.NList.ItemsSource)
    $idx = [Array]::IndexOf($list, $n)
    try {
        $wasNew = $n.IsNew
        $text = [HaloNotes]::Delete($n)
        $script:NCur = $null
        if (-not $wasNew) {
            $script:NUndo = @{ Path = $n.Path; Text = $text }
            $script:NW.ToastText.Text = "Deleted  " + [char]0x201C + $n.DisplayTitle + [char]0x201D
            $script:NW.Toast.Visibility = 'Visible'
            $script:ToastTimer.Stop(); $script:ToastTimer.Start()
        }
        Refresh-TagBar; Refresh-NoteList
        $rest = @($script:NW.NList.ItemsSource)
        $next = if ($rest.Count -gt 0) { $rest[[Math]::Min([Math]::Max($idx, 0), $rest.Count - 1)] } else { $null }
        if ($next) { $script:NW.NList.SelectedItem = $next } else { Load-NoteIntoEditor $null }
    } catch { Set-NotesStatus "Couldn't delete: $($_.Exception.Message)" }
}
function Undo-Delete {
    $u = $script:NUndo; if (-not $u) { return }
    $script:NUndo = $null; $script:ToastTimer.Stop(); $script:NW.Toast.Visibility = 'Collapsed'
    try {
        Close-CurrentNote
        $n = [HaloNotes]::Restore($u.Path, $u.Text)
        Refresh-TagBar; Refresh-NoteList $n; Load-NoteIntoEditor $n
        Set-NotesStatus 'Restored'
    } catch { Set-NotesStatus "Couldn't restore: $($_.Exception.Message)" }
}

# ---- smart Markdown editing -------------------------------------------------------------
# Logical line around the caret (TextBox wraps visually, so work on the raw text).
function Get-LineSpan($tb) {
    $t = $tb.Text; $c = $tb.CaretIndex
    $s = if ($c -gt 0) { $t.LastIndexOf("`n", [Math]::Max(0, $c - 1)) + 1 } else { 0 }
    if ($c -gt 0 -and $c -le $t.Length -and $t[$c - 1] -eq "`n") { $s = $c }
    $e = $t.IndexOf("`n", $c); if ($e -lt 0) { $e = $t.Length }
    $line = $t.Substring($s, $e - $s).TrimEnd("`r")
    return @{ Start = $s; End = $e; Line = $line }
}
$script:ListRx = '^(\s*)(?:([-*+]) \[([ xX])\] |([-*+]) |(\d+)([.)]) )'
function Invoke-SmartKey($tb, $e) {
    $ctrl  = [System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control
    $shift = [System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift
    $key = if ($e.Key -eq 'System') { $e.SystemKey } else { $e.Key }
    if ($key -eq 'Return' -and -not $ctrl -and -not $shift) {
        $sp = Get-LineSpan $tb
        $m = [regex]::Match($sp.Line, $script:ListRx)
        if (-not $m.Success -or $tb.SelectionLength -gt 0) { return }
        $indent = $m.Groups[1].Value
        if ($sp.Line.Trim() -eq $m.Value.Trim()) {
            # empty list item -> end the list
            $tb.Select($sp.Start, $sp.Line.Length); $tb.SelectedText = ''; $tb.CaretIndex = $sp.Start
        } else {
            $next = if ($m.Groups[3].Success) { "$($m.Groups[2].Value) [ ] " }
                    elseif ($m.Groups[4].Success) { "$($m.Groups[4].Value) " }
                    else { "$([int]$m.Groups[5].Value + 1)$($m.Groups[6].Value) " }
            $ins = "`r`n" + $indent + $next
            $c = $tb.CaretIndex
            $tb.SelectedText = $ins; $tb.CaretIndex = $c + $ins.Length
        }
        $e.Handled = $true; return
    }
    if ($key -eq 'Tab' -and -not $ctrl) {
        $sp = Get-LineSpan $tb
        if (-not [regex]::IsMatch($sp.Line, $script:ListRx)) { return }
        $c = $tb.CaretIndex
        if ($shift) {
            if ($sp.Line.StartsWith('  ')) { $tb.Select($sp.Start, 2); $tb.SelectedText = ''; $tb.CaretIndex = [Math]::Max($sp.Start, $c - 2) }
        } else { $tb.Select($sp.Start, 0); $tb.SelectedText = '  '; $tb.CaretIndex = $c + 2 }
        $e.Handled = $true; return
    }
    if ($ctrl -and $key -in @('B', 'I')) {
        $mk = if ($key -eq 'B') { '**' } else { '*' }
        $sel = $tb.SelectedText; $c = $tb.SelectionStart
        $tb.SelectedText = "$mk$sel$mk"
        if ($sel) { $tb.Select($c, $sel.Length + 2 * $mk.Length) } else { $tb.CaretIndex = $c + $mk.Length }
        $e.Handled = $true; return
    }
    if ($ctrl -and $key -eq 'K') {
        $sel = $tb.SelectedText; if (-not $sel) { $sel = 'link' }
        $c = $tb.SelectionStart
        $tb.SelectedText = "[$sel](https://)"
        $tb.Select($c + $sel.Length + 3, 8)
        $e.Handled = $true; return
    }
    if ($ctrl -and ($key -eq 'L' -or $key -eq 'Return')) {
        # Ctrl+L: make the line a checklist item / remove it;  Ctrl+Enter: tick / untick
        $sp = Get-LineSpan $tb; $line = $sp.Line; $c = $tb.CaretIndex
        $m = [regex]::Match($line, '^(\s*)[-*+] \[([ xX])\] ')
        if ($key -eq 'Return') {
            if (-not $m.Success) { return }
            $box = $sp.Start + $m.Groups[1].Length + 3
            $tb.Select($box, 1); $tb.SelectedText = $(if ($m.Groups[2].Value -eq ' ') { 'x' } else { ' ' }); $tb.CaretIndex = $c
        } elseif ($m.Success) {
            $tb.Select($sp.Start + $m.Groups[1].Length, 6); $tb.SelectedText = ''; $tb.CaretIndex = [Math]::Max($sp.Start, $c - 6)
        } else {
            $lm = [regex]::Match($line, '^(\s*)(?:[-*+] |\d+[.)] )?')
            $tb.Select($sp.Start + $lm.Groups[1].Length, $lm.Length - $lm.Groups[1].Length); $tb.SelectedText = '- [ ] '
            $tb.CaretIndex = [Math]::Min($tb.Text.Length, $c + 6 - ($lm.Length - $lm.Groups[1].Length))
        }
        $e.Handled = $true; return
    }
}

# ---- preview mode: formatted reading view with clickable checkboxes -----------------------------
$script:NPreview = $false
function New-Brush([string]$hex) { $b = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($hex)); $b.Freeze(); return $b }
function Add-Inlines($target, [string]$text) {
    # **bold**, *italic*, `code`, [text](url), bare links and #tags
    $rx = '(\*\*|__)(?<b>.+?)\1|(?<![\w*])\*(?!\s)(?<i>.+?)(?<!\s)\*(?!\w)|`(?<c>[^`]+)`|\[(?<lt>[^\]]+)\]\((?<lu>https?://[^)\s]+)\)|(?<u>https?://[^\s<]+)|(?<![\w&/#])#(?<t>[\p{L}\p{Nd}_][\p{L}\p{Nd}_\-]*)'
    $pos = 0
    foreach ($m in [regex]::Matches($text, $rx)) {
        if ($m.Index -gt $pos) { $target.Add((New-Object System.Windows.Documents.Run $text.Substring($pos, $m.Index - $pos))) }
        if ($m.Groups['b'].Success)      { $r = New-Object System.Windows.Documents.Bold (New-Object System.Windows.Documents.Run $m.Groups['b'].Value); $target.Add($r) }
        elseif ($m.Groups['i'].Success)  { $r = New-Object System.Windows.Documents.Italic (New-Object System.Windows.Documents.Run $m.Groups['i'].Value); $target.Add($r) }
        elseif ($m.Groups['c'].Success)  {
            $r = New-Object System.Windows.Documents.Run (' ' + $m.Groups['c'].Value + ' ')
            $r.FontFamily = New-Object System.Windows.Media.FontFamily 'Cascadia Mono, Consolas'; $r.FontSize = 13.5; $r.Background = $script:PvBrush.Code
            $target.Add($r)
        }
        elseif ($m.Groups['lu'].Success -or $m.Groups['u'].Success) {
            $url = if ($m.Groups['lu'].Success) { $m.Groups['lu'].Value } else { $m.Groups['u'].Value }
            $label = if ($m.Groups['lt'].Success) { $m.Groups['lt'].Value } else { $url }
            $h = New-Object System.Windows.Documents.Hyperlink (New-Object System.Windows.Documents.Run $label)
            $h.Foreground = $script:PvBrush.Accent; $h.Tag = $url; $h.Cursor = [System.Windows.Input.Cursors]::Hand
            $h.Add_Click({ param($s, $e) [HaloLauncher]::Start([string]$s.Tag, $null) })
            $target.Add($h)
        }
        else {
            $r = New-Object System.Windows.Documents.Run ('#' + $m.Groups['t'].Value)
            $r.Foreground = $script:PvBrush.Accent; $r.FontWeight = [System.Windows.FontWeights]::SemiBold
            $target.Add($r)
        }
        $pos = $m.Index + $m.Length
    }
    if ($pos -lt $text.Length) { $target.Add((New-Object System.Windows.Documents.Run $text.Substring($pos))) }
}
function Render-NotePreview {
    $n = $script:NCur
    if (-not $n) { return }
    if (-not $script:PvBrush) {
        $script:PvBrush = @{ Text = (New-Brush $script:Theme.Text); Sub = (New-Brush $script:Theme.Sub); Accent = (New-Brush $script:Theme.Accent1)
                             Code = (New-Brush $script:NTheme.NChip); Line = (New-Brush $script:NTheme.NBorder) }
    }
    $doc = New-Object System.Windows.Documents.FlowDocument
    $doc.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe UI Variable Text, Segoe UI'
    $doc.FontSize = 15; $doc.Foreground = $script:PvBrush.Text; $doc.PagePadding = New-Object System.Windows.Thickness 0, 0, 8, 24
    $doc.LineHeight = 23; $doc.TextAlignment = 'Left'
    $lines = ($n.Body -replace "`r`n", "`n") -split "`n"
    $list = $null; $listKind = $null; $code = $null
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i].TrimEnd()
        if ($line.TrimStart().StartsWith('```')) {
            if ($code) { $doc.Blocks.Add($code); $code = $null }
            else {
                $list = $null
                $code = New-Object System.Windows.Documents.Paragraph
                $code.FontFamily = New-Object System.Windows.Media.FontFamily 'Cascadia Mono, Consolas'; $code.FontSize = 13.5
                $code.Background = $script:PvBrush.Code; $code.Padding = New-Object System.Windows.Thickness 12, 8, 12, 8
            }
            continue
        }
        if ($code) { if ($code.Inlines.Count) { $code.Inlines.Add((New-Object System.Windows.Documents.LineBreak)) }; $code.Inlines.Add((New-Object System.Windows.Documents.Run $lines[$i])); continue }
        if (-not $line.Trim()) { $list = $null; continue }
        $m = [regex]::Match($line, '^(#{1,6})\s+(.*)$')
        if ($m.Success) {
            $list = $null
            $p = New-Object System.Windows.Documents.Paragraph
            $p.FontSize = @(0, 24, 20, 17.5, 16, 15, 15)[$m.Groups[1].Length]; $p.FontWeight = [System.Windows.FontWeights]::SemiBold
            $p.Margin = New-Object System.Windows.Thickness 0, 14, 0, 4
            Add-Inlines $p.Inlines $m.Groups[2].Value
            $doc.Blocks.Add($p); continue
        }
        if ($line -match '^\s*([-*_])(\s*\1){2,}\s*$') {
            $list = $null
            $p = New-Object System.Windows.Documents.Paragraph; $p.Margin = New-Object System.Windows.Thickness 0, 8, 0, 8
            $p.BorderBrush = $script:PvBrush.Line; $p.BorderThickness = New-Object System.Windows.Thickness 0, 0, 0, 1
            $doc.Blocks.Add($p); continue
        }
        $m = [regex]::Match($line, '^(\s*)[-*+]\s+\[([ xX])\]\s+(.*)$')
        if ($m.Success) {
            $list = $null
            $done = $m.Groups[2].Value -ne ' '
            $p = New-Object System.Windows.Documents.Paragraph
            $p.Margin = New-Object System.Windows.Thickness ([double]($m.Groups[1].Length * 10)), 2, 0, 2
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.IsChecked = $done; $cb.Tag = $i; $cb.Margin = New-Object System.Windows.Thickness 0, 0, 8, -3; $cb.Cursor = [System.Windows.Input.Cursors]::Hand
            $cb.Focusable = $false
            $cb.Add_Checked({   param($s, $e) Toggle-TaskLine ([int]$s.Tag) })
            $cb.Add_Unchecked({ param($s, $e) Toggle-TaskLine ([int]$s.Tag) })
            $p.Inlines.Add((New-Object System.Windows.Documents.InlineUIContainer $cb))
            $span = New-Object System.Windows.Documents.Span
            Add-Inlines $span.Inlines $m.Groups[3].Value
            if ($done) { $span.Foreground = $script:PvBrush.Sub; $span.TextDecorations = [System.Windows.TextDecorations]::Strikethrough }
            $p.Inlines.Add($span)
            $doc.Blocks.Add($p); continue
        }
        $m = [regex]::Match($line, '^(\s*)(?:([-*+])|(\d+)[.)])\s+(.*)$')
        if ($m.Success) {
            $kind = if ($m.Groups[3].Success) { 'Decimal' } else { 'Disc' }
            if (-not $list -or $listKind -ne $kind) {
                $list = New-Object System.Windows.Documents.List
                $list.MarkerStyle = $kind; $list.Margin = New-Object System.Windows.Thickness 0, 4, 0, 4; $list.Padding = New-Object System.Windows.Thickness 22, 0, 0, 0
                $listKind = $kind; $doc.Blocks.Add($list)
            }
            $p = New-Object System.Windows.Documents.Paragraph; $p.Margin = New-Object System.Windows.Thickness 0, 1, 0, 1
            Add-Inlines $p.Inlines $m.Groups[4].Value
            $list.ListItems.Add((New-Object System.Windows.Documents.ListItem $p))
            continue
        }
        $list = $null
        $m = [regex]::Match($line, '^>\s?(.*)$')
        $p = New-Object System.Windows.Documents.Paragraph
        $p.Margin = New-Object System.Windows.Thickness 0, 3, 0, 3
        if ($m.Success) {
            $p.Foreground = $script:PvBrush.Sub; $p.BorderBrush = $script:PvBrush.Accent; $p.BorderThickness = New-Object System.Windows.Thickness 3, 0, 0, 0
            $p.Padding = New-Object System.Windows.Thickness 12, 2, 0, 2
            Add-Inlines $p.Inlines $m.Groups[1].Value
        } else { Add-Inlines $p.Inlines $line }
        $doc.Blocks.Add($p)
    }
    if ($code) { $doc.Blocks.Add($code) }
    if ($doc.Blocks.Count -eq 0) {
        $p = New-Object System.Windows.Documents.Paragraph (New-Object System.Windows.Documents.Run 'Nothing here yet - double-click to write.')
        $p.Foreground = $script:PvBrush.Sub; $doc.Blocks.Add($p)
    }
    $script:NW.EdPreview.Document = $doc
}
# Tick / untick a checklist line straight from the preview (saved like a normal edit).
function Toggle-TaskLine([int]$index) {
    $n = $script:NCur; if (-not $n) { return }
    $lines = ($n.Body -replace "`r`n", "`n") -split "`n"
    if ($index -ge $lines.Count) { return }
    $m = [regex]::Match($lines[$index], '^(\s*[-*+]\s+\[)([ xX])(\].*)$')
    if (-not $m.Success) { return }
    $lines[$index] = $m.Groups[1].Value + $(if ($m.Groups[2].Value -eq ' ') { 'x' } else { ' ' }) + $m.Groups[3].Value
    $script:NW.EdBody.Text = ($lines -join "`r`n")      # goes through the normal edit + autosave path
    Render-NotePreview
}
function Set-PreviewMode([bool]$on) {
    $script:NPreview = $on
    $w = $script:NW
    if (-not $w) { return }
    if ($on -and $script:NCur) {
        Save-CurrentNote
        Render-NotePreview
        $w.EdBody.Visibility = 'Collapsed'; $w.EdBodyHint.Visibility = 'Collapsed'; $w.EdPreview.Visibility = 'Visible'
        $w.ViewGlyph.Text = [string][char]0xE70F; $w.BtnView.ToolTip = 'Edit (Ctrl+Shift+V)'
    } else {
        $w.EdPreview.Visibility = 'Collapsed'; $w.EdBody.Visibility = 'Visible'
        Update-EditorHints
        $w.ViewGlyph.Text = [string][char]0xE890; $w.BtnView.ToolTip = 'Preview (Ctrl+Shift+V)'
    }
}

# ---- window ---------------------------------------------------------------------------------
function Initialize-NotesWindow {
    $th = @{}; foreach ($k in $script:Theme.Keys) { $th[$k] = $script:Theme[$k] }; foreach ($k in $script:NTheme.Keys) { $th[$k] = $script:NTheme[$k] }
    $x = $script:NotesXaml
    foreach ($k in $th.Keys) { $x = $x.Replace("%$k%", $th[$k]) }
    $win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml]$x)))
    $script:NotesWin = $win
    $w = @{}
    foreach ($n in 'NCount','BtnNew','BtnNew2','NSearch','NSearchHint','SortEdited','SortCreated','SortTitle','TagBar','NList','NListEmpty',
                   'Toast','ToastText','ToastUndo','EdCrumb','BtnPin','PinGlyph','BtnCopy','BtnShare','BtnExport','BtnDelete','BtnMore',
                   'EditorPane','EdTitle','EdTitleHint','EdMeta','EdBody','EdBodyHint','EmptyPane','EmptyIcon','NStats','NStatus','NStatusShow',
                   'BtnView','ViewGlyph','EdPreview') {
        $w[$n] = $win.FindName($n)
    }
    $script:NW = $w
    $win.Icon = Get-NoteIcon 64
    $w.EmptyIcon.Source = Get-NoteIcon 128

    # Windows 11 Mica + dark title bar (falls back to the solid background elsewhere)
    $win.Add_SourceInitialized({
        try {
            $h = (New-Object System.Windows.Interop.WindowInteropHelper($script:NotesWin)).Handle
            if ([HaloDwm]::Apply($h, $script:IsDark)) {
                $script:NotesWin.Background = [System.Windows.Media.Brushes]::Transparent
                [System.Windows.Interop.HwndSource]::FromHwnd($h).CompositionTarget.BackgroundColor = [System.Windows.Media.Colors]::Transparent
            }
        } catch {}
    })
    # restore size / position
    try {
        $b = ([string]$script:Config.NotesWindow).Split(',') | ForEach-Object { [double]$_ }
        if (@($b).Count -eq 4 -and $b[2] -ge 760 -and $b[3] -ge 460) {
            $va = [System.Windows.SystemParameters]::VirtualScreenWidth
            if ($b[0] -ge -50 -and $b[0] -lt $va - 100) { $win.WindowStartupLocation = 'Manual'; $win.Left = $b[0]; $win.Top = [Math]::Max(0, $b[1]); $win.Width = $b[2]; $win.Height = $b[3] }
        }
    } catch {}

    # closing only hides (fast to reopen); everything is saved first
    $win.Add_Closing({
        param($s, $e)
        $e.Cancel = $true
        try { Close-CurrentNote } catch {}
        try {
            if ($script:NotesWin.WindowState -eq 'Normal') {
                $script:Config.NotesWindow = ('{0:0},{1:0},{2:0},{3:0}' -f $script:NotesWin.Left, $script:NotesWin.Top, $script:NotesWin.Width, $script:NotesWin.Height)
                Save-Config
            }
        } catch {}
        $script:NotesWin.Hide()
        $script:NRelTimer.Stop()
    })
    $win.Add_Activated({
        try {
            if (-not $script:NDirty -and [HaloNotes]::Rescan()) {
                $cur = $script:NCur
                Refresh-TagBar; Refresh-NoteList
                if ($cur -and [HaloNotes]::All.Contains($cur)) { Load-NoteIntoEditor $cur } elseif ($cur) { Load-NoteIntoEditor $null }
            }
        } catch {}
    })

    # list + filters
    $w.NList.Add_SelectionChanged({
        if ($script:NListBusy) { return }
        $sel = $script:NW.NList.SelectedItem
        if ([object]::ReferenceEquals($sel, $script:NCur)) { return }
        Close-CurrentNote
        Load-NoteIntoEditor $sel
    })
    $script:NSearchTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:NSearchTimer.Interval = [TimeSpan]::FromMilliseconds(120)
    $script:NSearchTimer.Add_Tick({ $script:NSearchTimer.Stop(); Refresh-NoteList })
    $w.NSearch.Add_TextChanged({
        $script:NW.NSearchHint.Visibility = if ($script:NW.NSearch.Text) { 'Collapsed' } else { 'Visible' }
        $script:NSearchTimer.Stop(); $script:NSearchTimer.Start()
    })
    $w.NSearch.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -eq 'Escape' -and $script:NW.NSearch.Text) { $script:NW.NSearch.Text = ''; $e.Handled = $true }
        elseif ($e.Key -eq 'Down' -or $e.Key -eq 'Return') {
            $items = @($script:NW.NList.ItemsSource)
            if ($items.Count -gt 0) { $script:NW.NList.SelectedIndex = 0; $script:NW.EdBody.Focus() | Out-Null; $e.Handled = $true }
        }
    })
    $w.SortEdited.Add_Checked({  $script:NSort = 'updated'; if ($script:NW) { Refresh-NoteList } })
    $w.SortCreated.Add_Checked({ $script:NSort = 'created'; Refresh-NoteList })
    $w.SortTitle.Add_Checked({   $script:NSort = 'title';   Refresh-NoteList })

    # editor
    $onEdit = {
        if ($script:NLoading -or -not $script:NCur) { return }
        $script:NCur.Title = $script:NW.EdTitle.Text
        $script:NCur.Body  = $script:NW.EdBody.Text -replace "`r`n", "`n"
        $script:NDirty = $true
        Update-EditorHints; Update-NotesStats
        $script:NSaveTimer.Stop(); $script:NSaveTimer.Start()
    }
    $w.EdTitle.Add_TextChanged($onEdit)
    $w.EdBody.Add_TextChanged($onEdit)
    $w.EdTitle.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -eq 'Return' -or ($e.Key -eq 'Down' -and $script:NW.EdTitle.CaretIndex -eq $script:NW.EdTitle.Text.Length)) {
            $script:NW.EdBody.Focus() | Out-Null; $script:NW.EdBody.CaretIndex = 0; $e.Handled = $true
        }
    })
    $w.EdBody.Add_PreviewKeyDown({ param($s, $e) try { Invoke-SmartKey $script:NW.EdBody $e } catch {} })
    $w.EdBody.Add_LostKeyboardFocus({ try { Save-CurrentNote } catch {} })

    # buttons + menus
    $w.BtnNew.Add_Click({ New-NoteInWindow })
    $w.BtnNew2.Add_Click({ New-NoteInWindow })
    $w.ToastUndo.Add_Click({ Undo-Delete })
    $w.NStatusShow.Add_Click({ if ($script:NStatusPath) { [HaloLauncher]::Start('explorer.exe', "/select,`"$($script:NStatusPath)`"") } })
    $w.BtnPin.Add_Click({ Toggle-NotePin $script:NCur })
    $w.BtnView.Add_Click({ Set-PreviewMode (-not $script:NPreview) })
    $w.EdPreview.Add_MouseDoubleClick({ Set-PreviewMode $false; $script:NW.EdBody.Focus() | Out-Null })
    $w.BtnDelete.Add_Click({ Delete-CurrentNote })
    $script:MenuCopy = New-NotesMenu @(
        @{ Text = 'Copy text';            Glyph = [string][char]0xE8C8; Keys = 'Ctrl+Shift+C'; Do = { Copy-Note $script:NCur 'text' } },
        @{ Text = 'Copy with formatting'; Glyph = [string][char]0xE8D2; Keys = '';             Do = { Copy-Note $script:NCur 'html' } },
        @{ Text = 'Copy as Markdown';     Glyph = [string][char]0xE943; Keys = '';             Do = { Copy-Note $script:NCur 'markdown' } })
    $script:MenuShare = New-NotesMenu @(
        @{ Text = 'Share' + [char]0x2026;          Glyph = [string][char]0xE72D; Keys = 'Ctrl+Shift+S'; Do = { Share-Note $script:NCur $false } },
        @{ Text = 'Share as file' + [char]0x2026;  Glyph = [string][char]0xE8A5; Keys = '';             Do = { Share-Note $script:NCur $true } },
        @{ Text = 'Send by email';                 Glyph = [string][char]0xE715; Keys = '';             Do = { Email-Note $script:NCur } })
    $script:MenuExport = New-NotesMenu @(
        @{ Text = 'Markdown (.md)' + [char]0x2026;     Glyph = [string][char]0xE8A5; Keys = 'Ctrl+E'; Do = { Export-Note $script:NCur 'md' } },
        @{ Text = 'Plain text (.txt)' + [char]0x2026;  Glyph = [string][char]0xE8A5; Keys = '';       Do = { Export-Note $script:NCur 'txt' } },
        @{ Text = 'Web page (.html)' + [char]0x2026;   Glyph = [string][char]0xE774; Keys = '';       Do = { Export-Note $script:NCur 'html' } },
        @{ Text = 'PDF / Print' + [char]0x2026;        Glyph = [string][char]0xE749; Keys = 'Ctrl+Shift+P'; Do = { Print-Note $script:NCur } },
        '-',
        @{ Text = 'All notes (.zip)' + [char]0x2026;   Glyph = [string][char]0xE8B7; Keys = '';       Do = { Export-AllNotes } })
    $script:MenuMore = New-NotesMenu @(
        @{ Text = 'Duplicate';                     Glyph = [string][char]0xE8C8; Keys = 'Ctrl+D'; Do = { Duplicate-CurrentNote } },
        @{ Text = 'Open in another app';           Glyph = [string][char]0xE8E5; Keys = '';       Do = { if ($script:NCur -and -not $script:NCur.IsNew) { Save-CurrentNote; [HaloLauncher]::Start($script:NCur.Path, $null) } } },
        @{ Text = 'Show file in folder';           Glyph = [string][char]0xE838; Keys = '';       Do = { if ($script:NCur -and -not $script:NCur.IsNew) { [HaloLauncher]::Start('explorer.exe', "/select,`"$($script:NCur.Path)`"") } } },
        '-',
        @{ Text = 'Open notes folder';             Glyph = [string][char]0xE8B7; Keys = '';       Do = { [HaloLauncher]::Start((Get-NotesFolder), $null) } },
        @{ Text = 'Markdown shortcuts';            Glyph = [string][char]0xE946; Keys = '';       Do = { Set-NotesStatus 'Ctrl+B bold  ·  Ctrl+I italic  ·  Ctrl+K link  ·  Ctrl+L checkbox  ·  Ctrl+Enter tick  ·  Tab indent' } })
    $w.BtnCopy.Add_Click({   Open-Menu $script:NW.BtnCopy   $script:MenuCopy })
    $w.BtnShare.Add_Click({  Open-Menu $script:NW.BtnShare  $script:MenuShare })
    $w.BtnExport.Add_Click({ Open-Menu $script:NW.BtnExport $script:MenuExport })
    $w.BtnMore.Add_Click({   Open-Menu $script:NW.BtnMore   $script:MenuMore })

    # window shortcuts
    $win.Add_PreviewKeyDown({
        param($s, $e)
        $mods = [System.Windows.Input.Keyboard]::Modifiers
        $ctrl = $mods -band [System.Windows.Input.ModifierKeys]::Control
        $shift = $mods -band [System.Windows.Input.ModifierKeys]::Shift
        if (-not $ctrl) { return }
        $handled = $true
        switch ($e.Key) {
            'N'      { New-NoteInWindow }
            'F'      { $script:NW.NSearch.Focus() | Out-Null; $script:NW.NSearch.SelectAll() }
            'P'      { if ($shift) { Print-Note $script:NCur } else { Toggle-NotePin $script:NCur } }
            'D'      { Duplicate-CurrentNote }
            'E'      { Export-Note $script:NCur 'md' }
            'S'      { if ($shift) { Share-Note $script:NCur $false } else { Save-CurrentNote; Set-NotesStatus 'Saved' } }
            'C'      { if ($shift) { Copy-Note $script:NCur 'text' } else { $handled = $false } }
            'Delete' { Delete-CurrentNote }
            'W'      { $script:NotesWin.Close() }
            'V'      { if ($shift) { Set-PreviewMode (-not $script:NPreview) } else { $handled = $false } }
            default  { $handled = $false }
        }
        if ($handled) { $e.Handled = $true }
    })

    # keep "5 min ago" labels fresh while the window is open
    $script:NRelTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:NRelTimer.Interval = [TimeSpan]::FromSeconds(60)
    $script:NRelTimer.Add_Tick({ try { foreach ($n in [HaloNotes]::All) { $n.RefreshTime() }; Update-NotesStats } catch {} })
}

# Open the notes window (optionally on a specific note, or with a new one).
function Show-Notes([string]$Path = $null, [switch]$New, [string]$Title = '') {
    try {
        Ensure-Notes
        if (-not $script:NotesWin) { Initialize-NotesWindow }
        $w = $script:NW
        [void][HaloNotes]::Rescan()
        Refresh-TagBar
        if ($New) { New-NoteInWindow $Title }
        else {
            $target = if ($Path) { Find-NoteByPath $Path } else { $script:NCur }
            if ($target -and $w.NSearch.Text) { $w.NSearch.Text = '' }
            Refresh-NoteList $target
            if (-not $target) { $items = @($w.NList.ItemsSource); if ($items.Count -gt 0) { $target = $items[0] } }
            if ($target) { $w.NList.SelectedItem = $target; if (-not [object]::ReferenceEquals($script:NCur, $target)) { Close-CurrentNote; Load-NoteIntoEditor $target } }
            else { Load-NoteIntoEditor $null }
        }
        if ($script:NotesWin.WindowState -eq 'Minimized') { $script:NotesWin.WindowState = 'Normal' }
        $script:NotesWin.Show()
        $script:NotesWin.Activate() | Out-Null
        $h = (New-Object System.Windows.Interop.WindowInteropHelper($script:NotesWin)).Handle
        [void][SpotNative]::SetForegroundWindow($h)
        if ($script:NCur) { if ($script:NCur.IsNew) { $w.EdTitle.Focus() | Out-Null } else { $w.EdBody.Focus() | Out-Null } }
        $script:NRelTimer.Start()
    } catch {
        try { "$(Get-Date -Format o) notes error: $($_.Exception.Message) @@ LINE $($_.InvocationInfo.ScriptLineNumber)" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
    }
}
function Flush-Notes { try { if ($script:NotesWin) { Close-CurrentNote } } catch {} }
