# Measures this PC for its BGC rating: one CPU core's real speed, and how fast the games drive writes.
# Takes a few seconds. Writes a 512 MB test file in the games folder and deletes it again.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$inv = [Globalization.CultureInfo]::InvariantCulture
Add-Type -TypeDefinition @'
using System; using System.Diagnostics; using System.IO;
public static class BgcBench {
    // each step waits for the one before it and takes 4 clock ticks on current Intel and AMD chips, so time gives the real clock speed
    static ulong Chain(int n) { ulong x = 88172645463325252UL; for (int i = 0; i < n; i++) {
        x = x * 6364136223846793005UL + 1442695040888963407UL; x = x * 6364136223846793005UL + 1442695040888963407UL;
        x = x * 6364136223846793005UL + 1442695040888963407UL; x = x * 6364136223846793005UL + 1442695040888963407UL;
        x = x * 6364136223846793005UL + 1442695040888963407UL; x = x * 6364136223846793005UL + 1442695040888963407UL;
        x = x * 6364136223846793005UL + 1442695040888963407UL; x = x * 6364136223846793005UL + 1442695040888963407UL; } return x; }
    public static ulong Sink;
    public static double Ghz() { Sink += Chain(1000000); Sink += Chain(1000000); double best = 0;
        for (int r = 0; r < 8; r++) { Stopwatch w = Stopwatch.StartNew(); Sink += Chain(20000000); w.Stop(); best = Math.Max(best, 20000000.0 * 8 * 4 / w.Elapsed.TotalSeconds / 1e9); } return best; }
    public static double Write(string file) { byte[] b = new byte[4 << 20]; new Random(7).NextBytes(b);
        try { using (FileStream f = new FileStream(file, FileMode.Create, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough)) {
            f.Write(b, 0, b.Length); Stopwatch w = Stopwatch.StartNew(); for (int i = 0; i < 128; i++) f.Write(b, 0, b.Length); f.Flush(true); w.Stop(); return 512 * 1.048576 / w.Elapsed.TotalSeconds; } }
        finally { try { File.Delete(file); } catch { } } }
}
'@
. (Join-Path $here 'Panel-Common.ps1')
$dir = $here; try { $x = Get-GamesDir (Read-Settings (Join-Path $here 'servers.json')) (Split-Path -Parent $here); if (Test-Path -LiteralPath $x) { $dir = $x } } catch { }      # the drive the servers are on
$g = [BgcBench]::Ghz(); $w = 0.0
$free = (New-Object IO.DriveInfo($dir.Substring(0, 1))).AvailableFreeSpace
if ($free -gt 5GB) { try { $w = [BgcBench]::Write((Join-Path $dir 'bgc-speed-test.tmp')) } catch { } }
[IO.File]::WriteAllText((Join-Path $here 'bench.json'), [string]::Format($inv, '{{"ghz":{0:0.00},"write":{1:0},"at":"{2}"}}', $g, $w, (Get-Date -Format 's')))
