using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

// Minimaler PDF-Textleser fuer Kontoauszuege: liefert Textstuecke mit Seite und Position.
public class PdfItem { public int P; public double X, Y; public string S; }

public class PdfText {
  static Encoding L1 = Encoding.GetEncoding(28591);
  byte[] data; string s;
  Dictionary<int, int> objPos = new Dictionary<int, int>();
  Dictionary<int, Dictionary<int, string>> cmaps = new Dictionary<int, Dictionary<int, string>>();

  public static List<PdfItem> Extract(string path) { var p = new PdfText(); return p.Run(path); }

  List<PdfItem> Run(string path) {
    data = File.ReadAllBytes(path); s = L1.GetString(data);
    foreach (Match m in Regex.Matches(s, @"(?<![0-9])(\d+)\s+0\s+obj")) objPos[int.Parse(m.Groups[1].Value)] = m.Index + m.Length;
    var res = new List<PdfItem>();
    int pageNo = 0;
    foreach (int pg in PageObjs()) {
      pageNo++;
      string pd = Dict(pg);
      var fonts = FontMap(pd);
      var contents = new List<int>();
      var mc = Regex.Match(pd, @"/Contents\s*(\[[^\]]*\]|\d+\s+0\s+R)");
      if (mc.Success) foreach (Match r in Regex.Matches(mc.Groups[1].Value, @"(\d+)\s+0\s+R")) contents.Add(int.Parse(r.Groups[1].Value));
      var sb = new StringBuilder();
      foreach (int c in contents) sb.Append(L1.GetString(Stream(c))).Append('\n');
      Interpret(sb.ToString(), fonts, pageNo, res);
    }
    return res;
  }

  string Obj(int n) { int st = objPos[n]; int en = s.IndexOf("endobj", st); return s.Substring(st, en - st); }
  string Dict(int n) { string o = Obj(n); int i = o.IndexOf("stream"); return i >= 0 ? o.Substring(0, i) : o; }
  int Ref(string d, string key) { var m = Regex.Match(d, "/" + key + @"\s+(\d+)\s+0\s+R"); return m.Success ? int.Parse(m.Groups[1].Value) : -1; }

  byte[] Stream(int n) {
    int st = objPos[n]; int en = s.IndexOf("endobj", st);
    int si = s.IndexOf("stream", st); if (si < 0 || si > en) return new byte[0];
    string dict = s.Substring(st, si - st);
    si += 6; if (s[si] == '\r') si++; if (s[si] == '\n') si++;
    int len = -1; var ml = Regex.Match(dict, @"/Length\s+(\d+)(\s+0\s+R)?");
    if (ml.Success) { if (ml.Groups[2].Success) { var o = Obj(int.Parse(ml.Groups[1].Value)); len = int.Parse(Regex.Match(o, @"\d+").Value); } else len = int.Parse(ml.Groups[1].Value); }
    if (len < 0 || si + len > data.Length) len = s.IndexOf("endstream", si) - si;
    var raw = new byte[len]; Array.Copy(data, si, raw, 0, len);
    if (dict.Contains("FlateDecode")) {
      try { using (var ms = new MemoryStream(raw, 2, raw.Length - 2)) using (var ds = new DeflateStream(ms, CompressionMode.Decompress)) using (var o = new MemoryStream()) { ds.CopyTo(o); return o.ToArray(); } }
      catch { return new byte[0]; }
    }
    return raw;
  }

  List<int> PageObjs() {
    var root = Regex.Match(s, @"/Root\s+(\d+)\s+0\s+R"); var list = new List<int>();
    int pages = Ref(Dict(int.Parse(root.Groups[1].Value)), "Pages");
    Walk(pages, list); return list;
  }
  void Walk(int n, List<int> list) {
    string d = Dict(n);
    if (Regex.IsMatch(d, @"/Type\s*/Pages")) {
      var mk = Regex.Match(d, @"/Kids\s*\[([^\]]*)\]");
      foreach (Match r in Regex.Matches(mk.Groups[1].Value, @"(\d+)\s+0\s+R")) Walk(int.Parse(r.Groups[1].Value), list);
    } else list.Add(n);
  }

  // Schriftname -> (Objektnummer, Bytes pro Zeichen)
  Dictionary<string, int[]> FontMap(string pageDict) {
    var map = new Dictionary<string, int[]>();
    string res = pageDict; int rr = Ref(pageDict, "Resources"); if (rr >= 0) res = Dict(rr);
    string fd = null;
    var mf = Regex.Match(res, @"/Font\s*(\d+)\s+0\s+R"); if (mf.Success) fd = Dict(int.Parse(mf.Groups[1].Value));
    else { var mi = Regex.Match(res, @"/Font\s*<<(.*?)>>", RegexOptions.Singleline); if (mi.Success) fd = mi.Groups[1].Value; }
    if (fd == null) return map;
    foreach (Match m in Regex.Matches(fd, @"/([A-Za-z0-9_+\-]+)\s+(\d+)\s+0\s+R")) {
      int fo = int.Parse(m.Groups[2].Value); string fdict = Dict(fo);
      int bpc = Regex.IsMatch(fdict, @"/Subtype\s*/Type0") ? 2 : 1;
      map[m.Groups[1].Value] = new[] { fo, bpc };
      if (!cmaps.ContainsKey(fo)) { int tu = Ref(fdict, "ToUnicode"); cmaps[fo] = tu >= 0 ? ParseCMap(L1.GetString(Stream(tu))) : null; }
    }
    return map;
  }

  static Dictionary<int, string> ParseCMap(string c) {
    var m = new Dictionary<int, string>();
    foreach (Match b in Regex.Matches(c, @"beginbfchar(.*?)endbfchar", RegexOptions.Singleline))
      foreach (Match p in Regex.Matches(b.Groups[1].Value, @"<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>")) m[Convert.ToInt32(p.Groups[1].Value, 16)] = Hex16(p.Groups[2].Value);
    foreach (Match b in Regex.Matches(c, @"beginbfrange(.*?)endbfrange", RegexOptions.Singleline)) {
      foreach (Match p in Regex.Matches(b.Groups[1].Value, @"<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(<([0-9A-Fa-f]+)>|\[([^\]]*)\])")) {
        int lo = Convert.ToInt32(p.Groups[1].Value, 16), hi = Convert.ToInt32(p.Groups[2].Value, 16);
        if (p.Groups[4].Success) { int dst = Convert.ToInt32(p.Groups[4].Value, 16); for (int i = lo; i <= hi; i++) m[i] = ((char)(dst + i - lo)).ToString(); }
        else { var arr = Regex.Matches(p.Groups[5].Value, @"<([0-9A-Fa-f]+)>"); for (int i = lo; i <= hi && i - lo < arr.Count; i++) m[i] = Hex16(arr[i - lo].Groups[1].Value); }
      }
    }
    return m;
  }
  static string Hex16(string h) { var sb = new StringBuilder(); for (int i = 0; i + 3 < h.Length + 0 && i + 4 <= h.Length; i += 4) sb.Append((char)Convert.ToInt32(h.Substring(i, 4), 16)); if (h.Length == 2) sb.Append((char)Convert.ToInt32(h, 16)); return sb.ToString(); }

  string Decode(byte[] b, int[] font) {
    var cm = font != null && cmaps.ContainsKey(font[0]) ? cmaps[font[0]] : null; int bpc = font != null ? font[1] : 1;
    var sb = new StringBuilder();
    for (int i = 0; i + bpc <= b.Length; i += bpc) {
      int code = bpc == 2 ? (b[i] << 8) | b[i + 1] : b[i];
      string u; if (cm != null && cm.TryGetValue(code, out u)) sb.Append(u); else if (bpc == 1) sb.Append(L1.GetString(new[] { b[i] }));
    }
    return sb.ToString();
  }

  // --- Content-Stream interpretieren ---
  static double[] Mul(double[] m, double[] n) { // m x n
    return new[] { m[0]*n[0] + m[1]*n[2], m[0]*n[1] + m[1]*n[3], m[2]*n[0] + m[3]*n[2], m[2]*n[1] + m[3]*n[3], m[4]*n[0] + m[5]*n[2] + n[4], m[4]*n[1] + m[5]*n[3] + n[5] };
  }
  void Interpret(string c, Dictionary<string, int[]> fonts, int page, List<PdfItem> res) {
    var ops = new List<object>();
    double[] ctm = { 1, 0, 0, 1, 0, 0 }, tm = { 1, 0, 0, 1, 0, 0 }, lm = { 1, 0, 0, 1, 0, 0 };
    var stack = new Stack<double[]>(); int[] font = null; double tl = 0;
    int i = 0, n = c.Length;
    Action<string> emit = str => { if (string.IsNullOrWhiteSpace(str)) return; var t = Mul(tm, ctm); res.Add(new PdfItem { P = page, X = t[4], Y = t[5], S = str }); };
    while (i < n) {
      char ch = c[i];
      if (char.IsWhiteSpace(ch)) { i++; continue; }
      if (ch == '%') { while (i < n && c[i] != '\n') i++; continue; }
      if (ch == '(') { var bytes = new List<byte>(); int depth = 1; i++;
        while (i < n && depth > 0) { char x = c[i];
          if (x == '\\') { i++; char e = c[i];
            if (e >= '0' && e <= '7') { int v = 0, k = 0; while (k < 3 && i < n && c[i] >= '0' && c[i] <= '7') { v = v * 8 + (c[i] - '0'); i++; k++; } bytes.Add((byte)v); continue; }
            switch (e) { case 'n': bytes.Add(10); break; case 'r': bytes.Add(13); break; case 't': bytes.Add(9); break; case 'b': bytes.Add(8); break; case 'f': bytes.Add(12); break; case '\r': case '\n': break; default: bytes.Add((byte)e); break; }
            i++; continue; }
          if (x == '(') depth++; else if (x == ')') { depth--; if (depth == 0) { i++; break; } }
          bytes.Add((byte)x); i++; }
        ops.Add(bytes.ToArray()); continue; }
      if (ch == '<' && i + 1 < n && c[i + 1] != '<') { int e = c.IndexOf('>', i); string h = Regex.Replace(c.Substring(i + 1, e - i - 1), @"\s", ""); if (h.Length % 2 == 1) h += "0";
        var b = new byte[h.Length / 2]; for (int k = 0; k < b.Length; k++) b[k] = Convert.ToByte(h.Substring(k * 2, 2), 16); ops.Add(b); i = e + 1; continue; }
      if (ch == '<' || ch == '>') { i += 2; continue; }
      if (ch == '[') { ops.Add("["); i++; continue; }
      if (ch == ']') { var arr = new List<object>(); while (ops.Count > 0 && !(ops[ops.Count - 1] is string && (string)ops[ops.Count - 1] == "[")) { arr.Insert(0, ops[ops.Count - 1]); ops.RemoveAt(ops.Count - 1); } if (ops.Count > 0) ops.RemoveAt(ops.Count - 1); ops.Add(arr); i++; continue; }
      if (ch == '/') { int st = i++; while (i < n && !char.IsWhiteSpace(c[i]) && "/[]()<>".IndexOf(c[i]) < 0) i++; ops.Add(c.Substring(st, i - st)); continue; }
      { int st = i; while (i < n && !char.IsWhiteSpace(c[i]) && "/[]()<>%".IndexOf(c[i]) < 0) i++; string tok = c.Substring(st, i - st);
        double d; if (double.TryParse(tok, NumberStyles.Float, CultureInfo.InvariantCulture, out d)) { ops.Add(d); continue; }
        Func<int, double> num = k => ops.Count - k >= 0 && ops[ops.Count - k] is double ? (double)ops[ops.Count - k] : 0;
        switch (tok) {
          case "q": stack.Push((double[])ctm.Clone()); break;
          case "Q": if (stack.Count > 0) ctm = stack.Pop(); break;
          case "cm": ctm = Mul(new[] { num(6), num(5), num(4), num(3), num(2), num(1) }, ctm); break;
          case "BT": tm = new double[] { 1, 0, 0, 1, 0, 0 }; lm = (double[])tm.Clone(); break;
          case "Tm": tm = new[] { num(6), num(5), num(4), num(3), num(2), num(1) }; lm = (double[])tm.Clone(); break;
          case "Td": case "TD": { double tx = num(2), ty = num(1); if (tok == "TD") tl = -ty; lm = Mul(new[] { 1, 0, 0, 1, tx, ty }, lm); tm = (double[])lm.Clone(); break; }
          case "TL": tl = num(1); break;
          case "T*": lm = Mul(new[] { 1, 0, 0, 1, 0, -tl }, lm); tm = (double[])lm.Clone(); break;
          case "Tf": { var fn = ops.Count >= 2 ? ops[ops.Count - 2] as string : null; if (fn != null && fn.StartsWith("/")) { int[] f; font = fonts.TryGetValue(fn.Substring(1), out f) ? f : null; } break; }
          case "Tj": case "'": case "\"": { if (tok != "Tj") { lm = Mul(new[] { 1, 0, 0, 1, 0, -tl }, lm); tm = (double[])lm.Clone(); } var b = ops.Count > 0 ? ops[ops.Count - 1] as byte[] : null; if (b != null) emit(Decode(b, font)); break; }
          case "TJ": { var arr = ops.Count > 0 ? ops[ops.Count - 1] as List<object> : null; if (arr != null) { var sb = new StringBuilder(); foreach (var o in arr) { if (o is byte[]) sb.Append(Decode((byte[])o, font)); else if (o is double && (double)o < -200) sb.Append(' '); } emit(sb.ToString()); } break; }
        }
        ops.Clear(); }
    }
  }
}
