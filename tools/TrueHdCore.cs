// Joins a Dolby TrueHD stream and an AC-3 stream into the combined form a Blu-ray disc needs.
//
// On a disc every TrueHD track carries an AC-3 version of itself, and players may stay silent
// without it. Matroska cannot hold the pair, so files made from discs usually lost it.
using System;
using System.IO;

public static class TrueHdCore
{
    // A TrueHD access unit lasts 1/1200 s and an AC-3 frame at 48 kHz 32 ms: 38.4 units, or 192 for five frames.
    const int UnitsPerFiveFrames = 192;

    static bool Fill(Stream s, byte[] b, int from, int to)
    {
        while (from < to)
        {
            int n = s.Read(b, from, to - from);
            if (n <= 0) return false;
            from += n;
        }
        return true;
    }

    // Size in bytes of the 48 kHz AC-3 frame with this header.
    static int FrameSize(byte[] b)
    {
        int[] kbps = { 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 448, 512, 576, 640 };
        int code = (b[4] & 63) >> 1;
        if (b[0] != 0x0b || b[1] != 0x77 || b[4] >> 6 != 0 || code >= kbps.Length) throw new InvalidDataException("not a 48 kHz AC-3 stream");
        return kbps[code] * 4;
    }

    // Returns the number of TrueHD units written.
    public static long Join(string trueHd, string ac3, string output)
    {
        byte[] unit = new byte[8192], frame = new byte[4096];
        long units = 0, frames = 0;
        using (Stream t = new BufferedStream(File.OpenRead(trueHd), 1 << 20))
        using (Stream a = new BufferedStream(File.OpenRead(ac3), 1 << 20))
        using (Stream o = new BufferedStream(File.Create(output), 1 << 20))
        {
            int size = 0;
            while (Fill(t, unit, 0, 4))
            {
                int length = ((unit[0] & 15) << 8 | unit[1]) * 2;
                if (length < 4) throw new InvalidDataException("damaged TrueHD stream");
                if (!Fill(t, unit, 4, length)) break;
                // Each frame comes before the units of its time. If the AC-3 ends first, its last frame is repeated.
                if (frames * UnitsPerFiveFrames <= units * 5)
                {
                    if (Fill(a, frame, 0, 8))
                    {
                        size = FrameSize(frame);
                        if (!Fill(a, frame, 8, size)) throw new InvalidDataException("incomplete AC-3 frame");
                    }
                    if (size == 0) throw new InvalidDataException("empty AC-3 stream");
                    o.Write(frame, 0, size);
                    frames++;
                }
                o.Write(unit, 0, length);
                units++;
            }
        }
        if (units == 0) throw new InvalidDataException("empty TrueHD stream");
        return units;
    }
}
