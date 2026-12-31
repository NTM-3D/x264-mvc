// Scales the pictures of a Blu-ray image subtitle track (PGS, .sup) to another picture size of the same shape.
//
// Palettes and times stay as they are: every new pixel gets the closest color its picture already uses, so fades and
// other changes of the palette keep working.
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

    static byte[] Scale(Picture q, double ratio, int newX, int newY)
    {
        int[] fx, fy; double[][] sx, sy;
        Shares(newX, q.NewWidth, q.X, ratio, out fx, out sx);
        Shares(newY, q.NewHeight, q.Y, ratio, out fy, out sy);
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
                    byte[] data = Pack(Scale(q, ratio, at(q.X), at(q.Y)), q.NewWidth, q.NewHeight);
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
}
