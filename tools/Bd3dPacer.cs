// Holds the read rate of a Blu-ray 3D ISO to a total for both views together.
//
// The muxer can only cap the clip of each view on its own, which would mean a
// fixed share for each. This works on the finished image instead: where both
// clips together ask for more than the limit, or the muxer's cap made a picture
// late, packets are given an earlier arrival time. Nothing is late, and how the views share the rate stays
// up to the content. Only arrival time stamps and clock references change.
using System;
using System.Collections.Generic;
using System.IO;

public static class Bd3dPacer
{
    const int Unit = 6144, Packet = 192;
    const long ClockDistance = 97 * 27000;  // at most 100 ms are allowed between two clock references
    const long ClockMargin = 20 * 27000;    // this close to that distance, the clock references decide
    const long Lead = 300 * 27000;          // a picture is complete this long before it is due

    public const double Allowance = 3008;    // kb/s that a total above the rate of one clip gives up, see below

    public sealed class Result
    {
        public long Packets, Moved;
        public double LargestShiftMs, StartShiftMs;
        public double StoredMbit;  // most video of one view that a player holds ahead of its decoding
    }

    static int ClipOf(byte[] b, int o, int previous)
    {
        bool dependent = false;
        for (int p = o; p < o + Unit; p += Packet)
        {
            int pid = ((b[p + 5] & 31) << 8) | b[p + 6];
            if (pid == 0x1011 || (pid >= 0x1100 && pid < 0x1fff)) return 0;
            if (pid == 0x1012) dependent = true;
        }
        return dependent ? 1 : previous;
    }

    static bool IsUnit(byte[] b, int o)
    {
        for (int p = o + 4; p < o + Unit; p += Packet)
            if (b[p] != 0x47) return false;
        return true;
    }

    static uint Stamp(byte[] b, int p)
    {
        return (uint)((b[p] & 63) << 24 | b[p + 1] << 16 | b[p + 2] << 8 | b[p + 3]);
    }

    static bool HasClock(byte[] b, int p)
    {
        return (b[p + 7] & 0x20) != 0 && b[p + 8] > 6 && (b[p + 9] & 0x10) != 0;
    }

    static long Clock(byte[] b, int q)
    {
        return ((long)b[q] << 25 | (long)b[q + 1] << 17 | (long)b[q + 2] << 9 | (long)b[q + 3] << 1 | (long)(b[q + 4] >> 7)) * 300
             + ((b[q + 4] & 1) << 8 | b[q + 5]);
    }

    // Decoding time of the PES packet that starts here (its presentation time if there is no other), or -1.
    static long PesTime(byte[] b, int p)
    {
        int q = p + 8 + ((b[p + 7] & 0x20) != 0 ? b[p + 8] + 1 : 0);
        if (q + 19 > p + Packet || b[q] != 0 || b[q + 1] != 0 || b[q + 2] != 1 || (b[q + 7] & 0x80) == 0) return -1;
        q += (b[q + 7] & 0x40) != 0 ? 14 : 9;
        return (long)(b[q] >> 1 & 7) << 30 | (long)b[q + 1] << 22 | (long)(b[q + 2] >> 1) << 15 | (long)b[q + 3] << 7 | (long)(b[q + 4] >> 1);
    }

    delegate bool UnitHandler(byte[] b, int o);

    static void Scan(FileStream f, bool write, UnitHandler handle)
    {
        byte[] buf = new byte[Unit * 2048];
        long pos = 0;
        int have = 0;
        f.Position = 0;
        while (true)
        {
            int n;
            while (have < buf.Length && (n = f.Read(buf, have, buf.Length - have)) > 0) have += n;
            int o = 0;
            bool dirty = false;
            while (o + Unit <= have)
            {
                if (buf[o + 4] == 0x47 && IsUnit(buf, o)) { dirty |= handle(buf, o); o += Unit; }
                else o += 2048;
            }
            if (dirty && write) { f.Position = pos; f.Write(buf, 0, o); }
            if (have < buf.Length) return;
            pos += o;
            have -= o;
            Buffer.BlockCopy(buf, o, buf, 0, have);
            f.Position = pos + have;
        }
    }

    // The highest constant rate for the packets of the video, in kb/s, next to the sound and subtitles of this M2TS file:
    // where they need the most, no more than 5 Mbit have to be sent before their time.
    public static double RoomForVideo(string path, double totalKbps)
    {
        List<double> kbit = new List<double>();
        Dictionary<int, int> second = new Dictionary<int, int>();
        using (FileStream f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16))
        {
            Scan(f, false, delegate(byte[] b, int o)
            {
                for (int p = o; p < o + Unit; p += Packet)
                {
                    int pid = ((b[p + 5] & 31) << 8) | b[p + 6], at;
                    if (pid < 0x1100 || pid >= 0x1fff) continue;
                    long stamp = (b[p + 5] & 0x40) != 0 ? PesTime(b, p) : -1;
                    if (stamp >= 0) second[pid] = (int)(stamp / 90000);
                    if (!second.TryGetValue(pid, out at)) continue;
                    while (kbit.Count <= at) kbit.Add(0);
                    kbit[at] += 1.504;
                }
                return false;
            });
        }
        double low = 0, high = totalKbps;
        for (int i = 0; i < 40; i++)
        {
            double video = (low + high) / 2, ahead = 0, most = 0;
            for (int k = kbit.Count - 1; k >= 0; k--)
            {
                ahead = Math.Max(0, ahead + kbit[k] + video - totalKbps);
                most = Math.Max(most, ahead);
            }
            if (most > 5000) high = video; else low = video;
        }
        return low;
    }

    public static Result Run(string path, double totalKbps, double clipKbps)
    {
        Result r = new Result();
        using (FileStream f = new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None, 1 << 16))
        {
            long[][] time = new long[2][];
            int[] count = new int[2];
            long[] wrap = new long[2], last = new long[] { -1, -1 };
            List<int>[] clocks = new List<int>[] { new List<int>(), new List<int>() };
            long[] offset = new long[] { long.MinValue, long.MinValue };  // clock reference minus arrival time
            Dictionary<int, long>[] due = new Dictionary<int, long>[] { new Dictionary<int, long>(), new Dictionary<int, long>() };
            long[] start = new long[] { long.MinValue, long.MinValue };
            List<long>[] decoded = new List<long>[] { new List<long>(), new List<long>() };
            List<int>[] size = new List<int>[] { new List<int>(), new List<int>() };  // packets of each picture
            int clip = 0;
            // Count first, so that the arrays never have to grow: that took twice their size.
            long[] total = new long[2];
            Scan(f, false, delegate(byte[] b, int o) { clip = ClipOf(b, o, clip); total[clip] += 32; return false; });
            time[0] = total[0] > 0 ? new long[total[0]] : null; time[1] = total[1] > 0 ? new long[total[1]] : null;
            clip = 0;
            Scan(f, false, delegate(byte[] b, int o)
            {
                clip = ClipOf(b, o, clip);
                for (int p = o; p < o + Unit; p += Packet)
                {
                    long t = Stamp(b, p) + wrap[clip];
                    if (last[clip] >= 0 && t < last[clip] - (1L << 29)) { t += 1L << 30; wrap[clip] += 1L << 30; }
                    last[clip] = t;
                    if (HasClock(b, p))
                    {
                        clocks[clip].Add(count[clip]);
                        offset[clip] = Clock(b, p + 10) - t;
                    }
                    int pid = ((b[p + 5] & 31) << 8) | b[p + 6];
                    long limit;
                    if ((b[p + 5] & 0x40) != 0 && pid >= 0x1011 && pid < 0x1fff && offset[clip] != long.MinValue)
                    {
                        long stamp = PesTime(b, p);
                        if (stamp >= 0)
                        {
                            // Sound from before the first picture is not played and must not pull the start forward.
                            long d = stamp * 300 - offset[clip] - Lead;
                            if (pid == 0x1011 + clip) { decoded[clip].Add(d + Lead); size[clip].Add(0); }
                            if (start[clip] == long.MinValue && (pid == 0x1011 || pid == 0x1012)) start[clip] = d;
                            due[clip][pid] = Math.Max(d, start[clip] == long.MinValue ? t : start[clip]);
                        }
                    }
                    if (pid == 0x1011 + clip && size[clip].Count > 0) size[clip][size[clip].Count - 1]++;
                    time[clip][count[clip]++] = due[clip].TryGetValue(pid, out limit) && limit < t ? limit : t;
                }
                return false;
            });
            if (time[0] == null || time[1] == null) throw new InvalidDataException("no 3D stream pair found in " + path);

            long[] first = new long[] { time[0][0], time[1][0] };
            // Schedule from the end, every packet as late as allowed: not later than the muxer put it, than
            // its picture is due, or than the total rate permits. Where both clips compete, the one that is due
            // later goes first, so that both share what has to be sent early. Near the largest distance between
            // two clock references it is the one closer to that.
            long gap = (long)Math.Ceiling(27e6 * 1504 / (totalKbps * 1000));
            long single = (long)Math.Ceiling(27e6 * 1504 / (clipKbps * 1000));
            long[] own = new long[] { single, single };
            // A total above the rate of one clip holds on average: a fixed distance between the packets of both, next to
            // the one inside each clip, would let far less through. They may be 500 packets ahead of an average that is
            // lower by as much, so that no quarter of a second has more than the total.
            long burst = 0;
            if (gap < single)
            {
                gap = (long)Math.Ceiling(27e6 * 1504 / ((totalKbps - Allowance) * 1000));
                burst = 500 * gap;
            }
            const long far = long.MaxValue / 4;
            // A packet that the muxer wrote after it was due, as a subtitle now and then, takes all packets before it along
            // and leaves a time without clock references behind. The clock references after it then come earlier, one
            // each ClockDistance, and everything is scheduled again: that only ever moves packets to an earlier time.
            for (int pass = 0; pass < 20; pass++)
            {
                r.Packets = 0;
                long[] next = new long[] { far, far }, clock = new long[] { far, far };
                long[] latest = new long[2], urgent = new long[2];
                int[] left = new int[] { count[0] - 1, count[1] - 1 };
                int[] mark = new int[] { clocks[0].Count - 1, clocks[1].Count - 1 };
                long now = far;
                while (left[0] >= 0 || left[1] >= 0)
                {
                    for (int c = 0; c < 2; c++)
                    {
                        int n = left[c];
                        latest[c] = n < 0 ? long.MinValue : Math.Min(time[c][n], next[c] - own[c]);
                        int toClock = mark[c] >= 0 && n >= 0 ? n - clocks[c][mark[c]] : 0;
                        urgent[c] = n < 0 ? long.MinValue : clock[c] - ClockDistance + toClock * own[c];
                    }
                    long slot = Math.Min(now - gap + burst, Math.Max(latest[0], latest[1]));
                    bool tight = Math.Max(urgent[0], urgent[1]) > slot - ClockMargin;
                    int pick = latest[0] < slot ? 1 : latest[1] < slot ? 0
                             : tight ? (urgent[0] >= urgent[1] ? 0 : 1)
                             : time[0][left[0]] >= time[1][left[1]] ? 0 : 1;
                    int k = left[pick]--;
                    time[pick][k] = next[pick] = slot;
                    now = Math.Min(now - gap, slot);
                    if (mark[pick] >= 0 && clocks[pick][mark[pick]] == k) { clock[pick] = slot; mark[pick]--; }
                    r.Packets++;
                }

                bool hole = false;
                for (int c = 0; c < 2; c++)
                {
                    for (int i = 1; i < clocks[c].Count; i++)
                    {
                        long limit = time[c][clocks[c][i - 1]] + ClockDistance;
                        if (time[c][clocks[c][i]] <= limit) continue;
                        time[c][clocks[c][i]] = limit;
                        hole = true;
                    }
                }
                if (!hole) break;
            }

            r.StartShiftMs = Math.Max(first[0] - time[0][0], first[1] - time[1][0]) / 27000.0;
            int[] at = new int[2], gone = new int[2];
            long[] stored = new long[2];
            clip = 0;
            Scan(f, true, delegate(byte[] b, int o)
            {
                clip = ClipOf(b, o, clip);
                bool changed = false;
                for (int p = o; p < o + Unit; p += Packet)
                {
                    long t = time[clip][at[clip]++];
                    if ((((b[p + 5] & 31) << 8) | b[p + 6]) == 0x1011 + clip)
                    {
                        while (gone[clip] < size[clip].Count && decoded[clip][gone[clip]] <= t) stored[clip] -= size[clip][gone[clip]++];
                        r.StoredMbit = Math.Max(r.StoredMbit, ++stored[clip] * 184 * 8 / 1e6);
                    }
                    long shift = (Stamp(b, p) - t) & 0x3fffffff;
                    if (shift == 0) continue;
                    r.Moved++;
                    r.LargestShiftMs = Math.Max(r.LargestShiftMs, (shift > 1 << 29 ? (1 << 30) - shift : shift) / 27000.0);
                    changed = true;
                    b[p] = (byte)((b[p] & 0xc0) | (int)(t >> 24 & 63));
                    b[p + 1] = (byte)(t >> 16);
                    b[p + 2] = (byte)(t >> 8);
                    b[p + 3] = (byte)t;
                    if (HasClock(b, p))
                    {
                        int q = p + 10;
                        long value = Clock(b, q) - (shift > 1 << 29 ? shift - (1L << 30) : shift);
                        if (value < 0) value += 300L << 33;
                        long basePart = value / 300, ext = value % 300;
                        b[q] = (byte)(basePart >> 25);
                        b[q + 1] = (byte)(basePart >> 17);
                        b[q + 2] = (byte)(basePart >> 9);
                        b[q + 3] = (byte)(basePart >> 1);
                        b[q + 4] = (byte)((basePart & 1) << 7 | 0x7e | ext >> 8);
                        b[q + 5] = (byte)ext;
                    }
                }
                return changed;
            });
        }
        return r;
    }
}
