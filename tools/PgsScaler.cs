// Scales the pictures of a Blu-ray image subtitle track (PGS, .sup) to another picture size of the same shape.
//
// Palettes and times stay as they are: every new pixel gets the closest color its picture already uses, so fades and
// other changes of the palette keep working.
//
// Also turns a side-by-side track, with every line drawn once for each eye, into one normal track and the depth of each line.
using System;
using System.Collections.Generic;
using System.IO;

public static class PgsScaler
{
    const int Palette = 0x14, Object = 0x15, Composition = 0x16, Windows = 0x17;

    sealed class Segment { public int Type; public byte[] Head, Data; public int Set; }
    sealed class Picture { public int Id, First, Last, Set, Width, Height, X, Y, NewWidth, NewHeight; public byte[] Pixels; public byte[] Colors; public long Visible = -1; public bool Shown; }

    static int U16(byte[] b, int i) { return b[i] << 8 | b[i + 1]; }
    static void Put16(byte[] b, int i, int v) { b[i] = (byte)(v >> 8); b[i + 1] = (byte)v; }

    static byte[] Unpack(byte[] d, int from, int width, int height)
    {
        byte[] p = new byte[width * height];
        int x = 0, y = 0, i = from;
        while (i < d.Length && y < height)
        {
            int color = d[i++], run = 1;
            if (color == 0)
            {
                if (i >= d.Length) break;
                int f = d[i++];
                if (f == 0) { x = 0; y++; continue; }
                run = f & 63;
                if ((f & 64) != 0) { if (i >= d.Length) break; run = run << 8 | d[i++]; }
                if ((f & 128) != 0) { if (i >= d.Length) break; color = d[i++]; }
            }
            for (; run > 0 && x < width; run--) p[y * width + x++] = (byte)color;
        }
        return p;
    }

    static byte[] Pack(byte[] p, int width, int height)
    {
        MemoryStream o = new MemoryStream();
        for (int y = 0; y < height; y++)
        {
            for (int x = 0; x < width; )
            {
                byte color = p[y * width + x];
                int run = 1;
                while (x + run < width && run < 16383 && p[y * width + x + run] == color) run++;
                x += run;
                if (color != 0 && run < 3) { for (; run > 0; run--) o.WriteByte(color); continue; }
                o.WriteByte(0);
                int f = color != 0 ? 128 : 0;
                if (run < 64) o.WriteByte((byte)(f | run));
                else { o.WriteByte((byte)(f | 64 | run >> 8)); o.WriteByte((byte)run); }
                if (color != 0) o.WriteByte(color);
            }
            o.WriteByte(0); o.WriteByte(0);
        }
        return o.ToArray();
    }

    // For each new pixel of a row or column that starts at start: the first old pixel it covers and the share of each.
    static void Shares(int start, int size, int oldStart, double ratio, out int[] first, out double[][] share)
    {
        first = new int[size]; share = new double[size][];
        double reach = Math.Max(1.0, ratio);
        for (int i = 0; i < size; i++)
        {
            double center = (start + i + 0.5) * ratio - 0.5 - oldStart;
            int a = (int)Math.Ceiling(center - reach), b = (int)Math.Floor(center + reach);
            double sum = 0;
            first[i] = a; share[i] = new double[b - a + 1];
            for (int k = a; k <= b; k++) sum += share[i][k - a] = Math.Max(0, 1 - Math.Abs(k - center) / reach);
            for (int k = a; k <= b; k++) share[i][k - a] /= sum;
        }
    }

    static byte[] Scale(Picture q, double ratio, double ratioY, int newX, int newY)
    {
        int[] fx, fy; double[][] sx, sy;
        Shares(newX, q.NewWidth, q.X, ratio, out fx, out sx);
        Shares(newY, q.NewHeight, q.Y, ratioY, out fy, out sy);
        // Colors weighted by how solid they are, so that the color of an invisible one does not show at the edges.
        double[][] color = new double[256][];
        bool[] used = new bool[256];
        foreach (byte b in q.Pixels) used[b] = true;
        List<int> choice = new List<int>();
        for (int c = 0; c < 256; c++)
        {
            double a = q.Colors[c * 4 + 3] / 255.0;
            color[c] = new double[] { q.Colors[c * 4] * a, q.Colors[c * 4 + 1] * a, q.Colors[c * 4 + 2] * a, a * 255 };
            if (used[c]) choice.Add(c);
        }
        Dictionary<int, byte> known = new Dictionary<int, byte>();
        byte[] o = new byte[q.NewWidth * q.NewHeight];
        double[] v = new double[4];
        for (int y = 0; y < q.NewHeight; y++)
            for (int x = 0; x < q.NewWidth; x++)
            {
                int one = -1; bool same = true;
                v[0] = v[1] = v[2] = v[3] = 0;
                for (int j = 0; j < sy[y].Length; j++)
                {
                    int py = Math.Min(q.Height - 1, Math.Max(0, fy[y] + j));
                    for (int i = 0; i < sx[x].Length; i++)
                    {
                        double w = sy[y][j] * sx[x][i];
                        if (w <= 0) continue;
                        int c = q.Pixels[py * q.Width + Math.Min(q.Width - 1, Math.Max(0, fx[x] + i))];
                        if (one < 0) one = c; else if (c != one) same = false;
                        for (int n = 0; n < 4; n++) v[n] += w * color[c][n];
                    }
                }
                if (same) { o[y * q.NewWidth + x] = (byte)one; continue; }
                int key = (int)(v[0] / 4) << 18 | (int)(v[1] / 4) << 12 | (int)(v[2] / 4) << 6 | (int)(v[3] / 4);
                byte best;
                if (!known.TryGetValue(key, out best))
                {
                    double least = double.MaxValue;
                    foreach (int c in choice)
                    {
                        double e = 0;
                        for (int n = 0; n < 4; n++) e += (v[n] - color[c][n]) * (v[n] - color[c][n]);
                        if (e < least) { least = e; best = (byte)c; }
                    }
                    known[key] = best;
                }
                o[y * q.NewWidth + x] = best;
            }
        return o;
    }

    // Writes the track input as output for pictures of width x height and the frame rate of the video (the code that
    // H.264 on Blu-ray uses: 1 = 23.976, 2 = 24, 3 = 25, 4 = 29.97, 6 = 50, 7 = 59.94). Returns the number of pictures.
    public static int Run(string input, string output, int width, int height, int rate)
    {
        byte[] file = File.ReadAllBytes(input);
        List<Segment> all = new List<Segment>();
        int oldWidth = 0, oldHeight = 0, sets = -1;
        for (int i = 0; i + 13 <= file.Length; )
        {
            int size = U16(file, i + 11);
            if (file[i] != 'P' || file[i + 1] != 'G' || i + 13 + size > file.Length) throw new InvalidDataException("not a PGS track");
            Segment s = new Segment(); s.Type = file[i + 10]; s.Head = new byte[10]; s.Data = new byte[size];
            Buffer.BlockCopy(file, i, s.Head, 0, 10); Buffer.BlockCopy(file, i + 13, s.Data, 0, size);
            if (s.Type == Composition)
            {
                sets++;
                int w = U16(s.Data, 0), h = U16(s.Data, 2);
                if (oldWidth == 0) { oldWidth = w; oldHeight = h; }
                if (w != oldWidth || h != oldHeight) throw new InvalidDataException("the pictures of the track are not all of the same size");
            }
            s.Set = sets; all.Add(s); i += 13 + size;
        }
        if (oldWidth == 0 || (long)oldWidth * height != (long)oldHeight * width) throw new InvalidDataException("the pictures of the track have another shape than the disc");
        double ratio = (double)oldWidth / width;

        // First the pictures, with the place and the most visible palette each is shown with.
        List<Picture> pictures = new List<Picture>();
        Dictionary<int, Picture> live = new Dictionary<int, Picture>();
        Dictionary<int, byte[]> colors = new Dictionary<int, byte[]>();
        for (int i = 0; i < all.Count; )
        {
            int end = i;
            byte[] shown = null;
            while (end < all.Count && all[end].Set == all[i].Set)
            {
                Segment s = all[end]; byte[] d = s.Data;
                if (s.Type == Composition)
                {
                    shown = d;
                    if ((d[7] & 0xC0) == 0x80) { live.Clear(); colors.Clear(); }
                }
                else if (s.Type == Palette)
                {
                    byte[] p;
                    // A changed copy: a picture keeps the palette it was shown with.
                    p = colors.TryGetValue(d[0], out p) ? (byte[])p.Clone() : new byte[1024];
                    for (int k = 2; k + 5 <= d.Length; k += 5) Buffer.BlockCopy(d, k + 1, p, d[k] * 4, 4);
                    colors[d[0]] = p;
                }
                else if (s.Type == Object && (d[3] & 0x80) != 0)
                {
                    Picture q = new Picture(); q.Id = U16(d, 0); q.First = end; q.Set = s.Set;
                    q.Width = U16(d, 7); q.Height = U16(d, 9);
                    MemoryStream m = new MemoryStream(); m.Write(d, 11, d.Length - 11);
                    while ((all[end].Data[3] & 0x40) == 0)
                    {
                        if (end + 1 >= all.Count || all[end + 1].Type != Object || (all[end + 1].Data[3] & 0x80) != 0) throw new InvalidDataException("a picture of the track is not complete");
                        end++; m.Write(all[end].Data, 4, all[end].Data.Length - 4);
                    }
                    q.Last = end; q.Pixels = Unpack(m.ToArray(), 0, q.Width, q.Height);
                    pictures.Add(q); live[q.Id] = q;
                }
                end++;
            }
            if (shown != null)
                for (int k = 11, n = 0; n < shown[10]; n++)
                {
                    Picture q; byte[] p;
                    if (live.TryGetValue(U16(shown, k), out q))
                    {
                        if (!q.Shown) { q.Shown = true; q.X = U16(shown, k + 4); q.Y = U16(shown, k + 6); }
                        if (colors.TryGetValue(shown[9], out p))
                        {
                            long visible = 0;
                            foreach (byte b in q.Pixels) visible += p[b * 4 + 3];
                            if (visible > q.Visible) { q.Visible = visible; q.Colors = p; }
                        }
                    }
                    k += (shown[k + 3] & 0x80) != 0 ? 16 : 8;
                }
            i = end;
        }

        // Both edges are rounded, so that pictures and windows side by side stay side by side.
        Func<int, int> at = delegate(int v) { return (int)Math.Floor(v / ratio + 0.5); };
        Dictionary<int, Picture> starts = new Dictionary<int, Picture>();
        foreach (Picture q in pictures)
        {
            q.NewWidth = Math.Max(8, at(q.X + q.Width) - at(q.X)); q.NewHeight = Math.Max(8, at(q.Y + q.Height) - at(q.Y));
            if (q.Colors == null) q.Colors = new byte[1024];
            starts[q.First] = q;
        }
        live.Clear();
        using (Stream o = new BufferedStream(File.Create(output), 1 << 20))
        {
            Action<byte[], int, byte[]> write = delegate(byte[] head, int type, byte[] d)
            {
                o.Write(head, 0, 10); o.WriteByte((byte)type); o.WriteByte((byte)(d.Length >> 8)); o.WriteByte((byte)d.Length); o.Write(d, 0, d.Length);
            };
            Dictionary<int, int[]> windows = new Dictionary<int, int[]>();
            for (int i = 0; i < all.Count; i++)
            {
                Segment s = all[i]; byte[] d = s.Data;
                if (s.Type == Composition)
                {
                    if ((d[7] & 0xC0) == 0x80) live.Clear();
                    windows.Clear();
                    for (int k = i; k < all.Count && all[k].Set == s.Set; k++)
                    {
                        if (starts.ContainsKey(k)) live[starts[k].Id] = starts[k];
                        if (all[k].Type != Windows) continue;
                        byte[] w = all[k].Data;
                        for (int n = 0, j = 1; n < w[0]; n++, j += 9)
                        {
                            int x = at(U16(w, j + 1)), y = at(U16(w, j + 3));
                            int[] r = { x, y, Math.Max(8, at(U16(w, j + 1) + U16(w, j + 5)) - x), Math.Max(8, at(U16(w, j + 3) + U16(w, j + 7)) - y) };
                            r[0] = Math.Min(r[0], width - r[2]); r[1] = Math.Min(r[1], height - r[3]);
                            windows[w[j]] = r;
                            for (int e = 0; e < 4; e++) Put16(w, j + 1 + 2 * e, r[e]);
                        }
                    }
                    Put16(d, 0, width); Put16(d, 2, height); d[4] = (byte)(rate << 4);
                    for (int k = 11, n = 0; n < d[10]; n++)
                    {
                        Picture q; int[] r;
                        int x = at(U16(d, k + 4)), y = at(U16(d, k + 6)), w = 0, h = 0;
                        bool cut = (d[k + 3] & 0x80) != 0;
                        if (live.TryGetValue(U16(d, k), out q)) { w = q.NewWidth; h = q.NewHeight; }
                        if (cut)
                        {
                            int cx = at(U16(d, k + 8)), cy = at(U16(d, k + 10));
                            int cw = at(U16(d, k + 8) + U16(d, k + 12)) - cx, ch = at(U16(d, k + 10) + U16(d, k + 14)) - cy;
                            if (q != null) { cx = Math.Min(cx, w - 1); cy = Math.Min(cy, h - 1); cw = Math.Min(cw, w - cx); ch = Math.Min(ch, h - cy); }
                            w = Math.Max(1, cw); h = Math.Max(1, ch);
                            Put16(d, k + 8, cx); Put16(d, k + 10, cy); Put16(d, k + 12, w); Put16(d, k + 14, h);
                        }
                        // Rounded at another place than where it was first shown, a picture can be a pixel over its window.
                        if (windows.TryGetValue(d[k + 2], out r)) { x = Math.Max(r[0], Math.Min(x, r[0] + r[2] - w)); y = Math.Max(r[1], Math.Min(y, r[1] + r[3] - h)); }
                        Put16(d, k + 4, x); Put16(d, k + 6, y);
                        k += cut ? 16 : 8;
                    }
                    write(s.Head, s.Type, d);
                }
                else if (starts.ContainsKey(i))
                {
                    Picture q = starts[i];
                    byte[] data = Pack(Scale(q, ratio, ratio, at(q.X), at(q.Y)), q.NewWidth, q.NewHeight);
                    for (int from = 0; from < data.Length; )
                    {
                        int lead = from == 0 ? 11 : 4, n = Math.Min(65500 - lead, data.Length - from);
                        byte[] part = new byte[lead + n];
                        Buffer.BlockCopy(d, 0, part, 0, 3);
                        part[3] = (byte)((from == 0 ? 0x80 : 0) | (from + n == data.Length ? 0x40 : 0));
                        if (from == 0)
                        {
                            part[4] = (byte)((data.Length + 4) >> 16); Put16(part, 5, data.Length + 4);
                            Put16(part, 7, q.NewWidth); Put16(part, 9, q.NewHeight);
                        }
                        Buffer.BlockCopy(data, from, part, lead, n);
                        write(s.Head, s.Type, part);
                        from += n;
                    }
                    i = q.Last;
                }
                else write(s.Head, s.Type, d);
            }
        }
        return pictures.Count;
    }

    // What a track shows from one moment on: Index is the whole picture, null when nothing is shown. Everything in it is
    // from Left to Right and from Top to Bottom, without the last column and row.
    sealed class Shown { public long Time; public byte[] Index, Colors; public bool Forced; public int Left = int.MaxValue, Right, Top = int.MaxValue, Bottom; }

    sealed class Stored { public int Width, Height; public byte[] Pixels; }

    static IEnumerable<Shown> Read(string input, int[] size)
    {
        byte[] file = File.ReadAllBytes(input);
        Dictionary<int, Stored> objects = new Dictionary<int, Stored>();
        Dictionary<int, byte[]> colors = new Dictionary<int, byte[]>();
        Dictionary<int, MemoryStream> parts = new Dictionary<int, MemoryStream>();
        byte[] now = null;
        long time = 0;
        for (int i = 0; i + 13 <= file.Length; )
        {
            int n = U16(file, i + 11), type = file[i + 10];
            if (file[i] != 'P' || file[i + 1] != 'G' || i + 13 + n > file.Length) break;
            byte[] d = new byte[n];
            Buffer.BlockCopy(file, i + 13, d, 0, n);
            if (type == Composition)
            {
                now = d; time = (long)U16(file, i + 2) << 16 | (long)U16(file, i + 4);
                if (size[0] == 0) { size[0] = U16(d, 0); size[1] = U16(d, 2); }
                if (U16(d, 0) != size[0] || U16(d, 2) != size[1]) throw new InvalidDataException("the pictures of the track are not all of the same size");
                if ((d[7] & 0xC0) == 0x80) { objects.Clear(); colors.Clear(); }
            }
            else if (type == Palette)
            {
                byte[] p;
                p = colors.TryGetValue(d[0], out p) ? (byte[])p.Clone() : new byte[1024];
                for (int k = 2; k + 5 <= n; k += 5) Buffer.BlockCopy(d, k + 1, p, d[k] * 4, 4);
                colors[d[0]] = p;
            }
            else if (type == Object)
            {
                int id = U16(d, 0), lead = 4;
                if ((d[3] & 0x80) != 0)
                {
                    Stored s = new Stored(); s.Width = U16(d, 7); s.Height = U16(d, 9);
                    objects[id] = s; parts[id] = new MemoryStream(); lead = 11;
                }
                MemoryStream m;
                if (parts.TryGetValue(id, out m))
                {
                    m.Write(d, lead, n - lead);
                    if ((d[3] & 0x40) != 0) { Stored s = objects[id]; s.Pixels = Unpack(m.ToArray(), 0, s.Width, s.Height); parts.Remove(id); }
                }
            }
            else if (type == 0x80 && now != null)
            {
                Shown s = new Shown(); s.Time = time;
                byte[] p;
                if (now[10] > 0 && colors.TryGetValue(now[9], out p))
                {
                    int empty = 255;
                    while (empty > 0 && p[empty * 4 + 3] != 0) empty--;
                    s.Colors = p; s.Index = new byte[size[0] * size[1]];
                    s.Index[0] = (byte)empty;
                    for (int k = 1; k < s.Index.Length; k *= 2) Buffer.BlockCopy(s.Index, 0, s.Index, k, Math.Min(k, s.Index.Length - k));
                    for (int k = 11, o = 0; o < now[10]; o++)
                    {
                        Stored q; bool cut = (now[k + 3] & 0x80) != 0;
                        if ((now[k + 3] & 0x40) != 0) s.Forced = true;
                        if (objects.TryGetValue(U16(now, k), out q) && q.Pixels != null)
                        {
                            int left = U16(now, k + 4), top = U16(now, k + 6);
                            int cx = cut ? U16(now, k + 8) : 0, cy = cut ? U16(now, k + 10) : 0;
                            int w = Math.Min(Math.Min(cut ? U16(now, k + 12) : q.Width, q.Width - cx), size[0] - left);
                            int h = Math.Min(Math.Min(cut ? U16(now, k + 14) : q.Height, q.Height - cy), size[1] - top);
                            if (w > 0 && h > 0)
                            {
                                s.Left = Math.Min(s.Left, left); s.Right = Math.Max(s.Right, left + w);
                                s.Top = Math.Min(s.Top, top); s.Bottom = Math.Max(s.Bottom, top + h);
                            }
                            for (int y = 0; y < h && w > 0; y++)
                                for (int x = 0; x < w; x++)
                                {
                                    byte v = q.Pixels[(cy + y) * q.Width + cx + x];
                                    if (p[v * 4 + 3] != 0) s.Index[(top + y) * size[0] + left + x] = v;
                                }
                        }
                        k += cut ? 16 : 8;
                    }
                }
                now = null;
                yield return s;
            }
            i += 13 + n;
        }
    }

    // First and last column and row with pixels at least this solid between two columns and two rows; null if there are none.
    static int[] Box(Shown s, int width, int from, int to, int top, int bottom, int solid)
    {
        int[] r = { int.MaxValue, -1, int.MaxValue, -1 };
        from = Math.Max(from, s.Left); to = Math.Min(to, s.Right); top = Math.Max(top, s.Top); bottom = Math.Min(bottom, s.Bottom);
        for (int y = top; y < bottom; y++)
            for (int x = from; x < to; x++)
                if (s.Colors[s.Index[y * width + x] * 4 + 3] >= solid)
                {
                    if (x < r[0]) r[0] = x;
                    if (x > r[1]) r[1] = x;
                    if (y < r[2]) r[2] = y;
                    r[3] = y;
                }
        return r[1] < 0 ? null : r;
    }

    // Whether both halves show the same. shift gets how far to the right the left eye sees it, compared to the right eye.
    static bool SameHalves(Shown s, int width, int height, out double shift)
    {
        int half = width / 2;
        shift = 0;
        int[] l = Box(s, width, 0, half, 0, height, 64), r = Box(s, width, half, 2 * half, 0, height, 64);
        if (l == null || r == null || Math.Abs(l[1] - l[0] - r[1] + r[0]) > 4 || Math.Abs(l[2] - r[2]) > 2 || Math.Abs(l[3] - r[3]) > 2) return false;
        int same = 0, any = 0, move = (r[0] + r[1] - l[0] - l[1]) / 2;
        for (int y = l[2]; y <= l[3]; y++)
            for (int x = l[0]; x <= l[1]; x++)
            {
                int other = Math.Min(2 * half - 1, Math.Max(half, x + move));
                bool a = s.Colors[s.Index[y * width + x] * 4 + 3] >= 64, b = s.Colors[s.Index[y * width + other] * 4 + 3] >= 64;
                if (a || b) any++;
                if (a && b) same++;
            }
        if (same < 0.6 * any) return false;
        shift = (l[0] + l[1] - r[0] - r[1]) / 2.0 + half;
        // Texts above each other can have different depths; the nearest counts, so that none ends up behind the picture.
        double nearest = shift;
        for (int y = l[2]; y <= l[3]; )
        {
            int end = y;
            while (end <= l[3] && Box(s, width, 0, 2 * half, end, end + 1, 64) != null) end++;
            if (end > y)
            {
                int[] a = Box(s, width, 0, half, y, end, 64), b = Box(s, width, half, 2 * half, y, end, 64);
                if (a != null && b != null && Math.Abs(a[1] - a[0] - b[1] + b[0]) <= 4) nearest = Math.Max(nearest, (a[0] + a[1] - b[0] - b[1]) / 2.0 + half);
            }
            y = end + 1;
        }
        if (nearest > shift + 2) shift = nearest;
        return true;
    }

    // Width and height of the pictures of a track, and 1 if it is side by side: both halves of its pictures show the same.
    public static int[] Look(string[] inputs)
    {
        int[] size = new int[2];
        int lines = 0, same = 0;
        double shift;
        foreach (string input in inputs)
            foreach (Shown s in Read(input, size))
            {
                if (s.Index == null || Box(s, size[0], 0, size[0], 0, size[1], 64) == null) continue;
                lines++;
                if (SameHalves(s, size[0], size[1], out shift)) same++;
            }
        return new int[] { size[0], size[1], lines > 0 && same >= 0.9 * lines ? 1 : 0 };
    }

    // Writes a side-by-side track as a normal one for pictures of width x height. Every time is put on a picture of the
    // video, which has rate (see Run) and fps. Returns the first picture of each line and its depth, in turn.
    public static int[] Join(string input, string output, int width, int height, int rate, double fps)
    {
        int[] size = new int[2];
        List<int> depths = new List<int>();
        using (Stream o = new BufferedStream(File.Create(output), 1 << 20))
        {
            int count = 0;
            long last = -1;
            bool visible = false;
            byte[] window = null;
            List<Shown> line = new List<Shown>();
            Action<long, int, byte[]> write = delegate(long frame, int type, byte[] d)
            {
                long t = (long)Math.Floor(frame * 90000 / fps + 1e-6);
                byte[] head = { (byte)'P', (byte)'G', (byte)(t >> 24), (byte)(t >> 16), (byte)(t >> 8), (byte)t, 0, 0, 0, 0, (byte)type, (byte)(d.Length >> 8), (byte)d.Length };
                o.Write(head, 0, 13); o.Write(d, 0, d.Length);
            };
            Func<int, int, int, byte[]> composition = delegate(int state, int update, int objects)
            {
                byte[] d = new byte[11 + 8 * objects];
                Put16(d, 0, width); Put16(d, 2, height); d[4] = (byte)(rate << 4); Put16(d, 5, count++ & 0xFFFF);
                d[7] = (byte)state; d[8] = (byte)update; d[10] = (byte)objects;
                return d;
            };
            Func<byte[], int, byte[]> palette = delegate(byte[] colors, int version)
            {
                byte[] d = new byte[2 + 5 * 256];
                d[1] = (byte)version;
                for (int k = 0; k < 256; k++) { d[2 + 5 * k] = (byte)k; Buffer.BlockCopy(colors, 4 * k, d, 3 + 5 * k, 4); }
                return d;
            };
            // One line: the same pixels, with one palette or more when it fades.
            Action flush = delegate
            {
                if (line.Count == 0) return;
                Shown best = line[0];
                long most = -1;
                foreach (Shown s in line)
                {
                    long sum = 0;
                    for (int y = s.Top; y < s.Bottom; y++)
                        for (int x = s.Left; x < s.Right; x++) sum += s.Colors[s.Index[y * size[0] + x] * 4 + 3];
                    if (sum > most) { most = sum; best = s; }
                }
                int half = size[0] / 2;
                double ratio = (double)half / width, ratioY = (double)size[1] / height, shift;
                int[] box = Box(best, size[0], 0, half, 0, size[1], 1);
                if (box == null) { line.Clear(); return; }
                bool known = SameHalves(best, size[0], size[1], out shift);
                int depth = !known && depths.Count > 0 ? depths[depths.Count - 1] : Math.Max(-127, Math.Min(127, (int)Math.Floor(shift / 2 / ratio + 0.5)));
                if (depth == 0) depth = 1;  // 0 marks a plane without depth
                Picture q = new Picture();
                q.X = box[0]; q.Y = box[2]; q.Width = box[1] - box[0] + 1; q.Height = box[3] - box[2] + 1; q.Colors = best.Colors;
                q.Pixels = new byte[q.Width * q.Height];
                for (int y = 0; y < q.Height; y++) Buffer.BlockCopy(best.Index, (q.Y + y) * size[0] + q.X, q.Pixels, y * q.Width, q.Width);
                int left = (int)Math.Floor(q.X / ratio + 0.5), top = (int)Math.Floor(q.Y / ratioY + 0.5);
                q.NewWidth = Math.Min(width, Math.Max(8, (int)Math.Floor((q.X + q.Width) / ratio + 0.5) - left));
                q.NewHeight = Math.Min(height, Math.Max(8, (int)Math.Floor((q.Y + q.Height) / ratioY + 0.5) - top));
                byte[] data = Pack(Scale(q, ratio, ratioY, left, top), q.NewWidth, q.NewHeight);
                // The plane moves the left eye's picture to the right by the depth.
                left = Math.Max(0, Math.Min(width - q.NewWidth, left - depth)); top = Math.Min(height - q.NewHeight, top);
                window = new byte[10]; window[0] = 1;
                Put16(window, 2, left); Put16(window, 4, top); Put16(window, 6, q.NewWidth); Put16(window, 8, q.NewHeight);
                depths.Add((int)line[0].Time); depths.Add(depth);
                for (int n = 0; n < line.Count; n++)
                {
                    long frame = line[n].Time;
                    byte[] c = composition(n == 0 ? 0x80 : 0, n == 0 ? 0 : 0x80, 1);
                    if (line[n].Forced) c[14] = 0x40;
                    Put16(c, 15, left); Put16(c, 17, top);
                    write(frame, Composition, c);
                    write(frame, Windows, window);
                    write(frame, Palette, palette(line[n].Colors, n));
                    if (n == 0)
                        for (int from = 0; from < data.Length; )
                        {
                            int lead = from == 0 ? 11 : 4, m = Math.Min(65500 - lead, data.Length - from);
                            byte[] part = new byte[lead + m];
                            part[3] = (byte)((from == 0 ? 0x80 : 0) | (from + m == data.Length ? 0x40 : 0));
                            if (from == 0) { part[4] = (byte)((data.Length + 4) >> 16); Put16(part, 5, data.Length + 4); Put16(part, 7, q.NewWidth); Put16(part, 9, q.NewHeight); }
                            Buffer.BlockCopy(data, from, part, lead, m);
                            write(frame, Object, part);
                            from += m;
                        }
                    write(frame, 0x80, new byte[0]);
                }
                visible = true;
                line.Clear();
            };
            Shown waiting = null;
            Action<Shown> take = delegate(Shown s)
            {
                if (s.Index == null)
                {
                    flush();
                    if (!visible) return;
                    write(s.Time, Composition, composition(0, 0, 0)); write(s.Time, Windows, window); write(s.Time, 0x80, new byte[0]);
                    visible = false;
                    return;
                }
                if (line.Count > 0)
                {
                    Shown a = line[0];
                    bool equal = a.Left == s.Left && a.Right == s.Right && a.Top == s.Top && a.Bottom == s.Bottom;
                    for (int y = s.Top; y < s.Bottom && equal; y++)
                        for (int k = y * size[0] + s.Left, end = y * size[0] + s.Right; k < end && equal; k++) equal = a.Index[k] == s.Index[k];
                    if (!equal) flush();
                    else
                    {
                        byte[] before = line[line.Count - 1].Colors;
                        for (int k = 0; k < 1024 && equal; k++) equal = before[k] == s.Colors[k];
                        if (equal) return;
                    }
                }
                line.Add(s);
            };
            foreach (Shown s in Read(input, size))
            {
                s.Time = Math.Max(last, (long)Math.Floor(s.Time / 90000.0 * fps + 0.5));
                // Of two changes on one picture only the second is seen.
                if (waiting != null && waiting.Time < s.Time) take(waiting);
                waiting = s; last = s.Time;
            }
            if (waiting != null) take(waiting);
            flush();
        }
        return depths.ToArray();
    }
}
