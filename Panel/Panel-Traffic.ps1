# Counts network bytes per game using Windows' own kernel network events (needs administrator).
# Sees only sizes, addresses and program ids, never what is inside the traffic. Writes traffic.json for the panel.
param([Parameter(Mandatory = $true)][string]$Panel)
$ErrorActionPreference = 'Continue'
$out = Join-Path $Panel 'traffic.json'
$err = Join-Path $Panel 'traffic-error.log'
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
public static class NetEtw {
    const string Name = "BlunderPanelNet";
    static readonly Guid Provider = new Guid("7dd42a49-5329-4832-8dfd-43d979153a88");
    static readonly Dictionary<uint, long[]> Totals = new Dictionary<uint, long[]>();
    static readonly Dictionary<string, long[]> Conns = new Dictionary<string, long[]>();   // "pid|address" -> in, out
    static HashSet<uint> watch = new HashSet<uint>();
    static HashSet<string> local = new HashSet<string>();
    delegate void RecordCallback(IntPtr rec);
    static RecordCallback cb;          // kept so it is never garbage collected
    static ulong session, trace;
    public static string Status = "starting";
    public static long Events;

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern uint StartTraceW(out ulong h, string name, IntPtr props);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern uint ControlTraceW(ulong h, string name, IntPtr props, uint code);
    [DllImport("advapi32.dll")] static extern uint EnableTraceEx2(ulong h, ref Guid p, uint code, byte level, ulong any, ulong all, uint timeout, IntPtr ep);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern ulong OpenTraceW(IntPtr logfile);
    [DllImport("advapi32.dll")] static extern uint ProcessTrace(ulong[] h, uint n, IntPtr a, IntPtr b);

    static IntPtr Props() {            // EVENT_TRACE_PROPERTIES (x64, 120 bytes) + room for two names
        int size = 120 + 1024;
        IntPtr p = Marshal.AllocHGlobal(size);
        for (int i = 0; i < size; i++) Marshal.WriteByte(p, i, 0);
        Marshal.WriteInt32(p, 0, size);           // Wnode.BufferSize
        Marshal.WriteInt32(p, 40, 1);             // Wnode.ClientContext = QPC clock
        Marshal.WriteInt32(p, 44, 0x00020000);    // Wnode.Flags = WNODE_FLAG_TRACED_GUID
        Marshal.WriteInt32(p, 48, 64);            // BufferSize KB
        Marshal.WriteInt32(p, 52, 8);             // MinimumBuffers
        Marshal.WriteInt32(p, 56, 64);            // MaximumBuffers
        Marshal.WriteInt32(p, 64, 0x100);         // LogFileMode = real time
        Marshal.WriteInt32(p, 68, 1);             // FlushTimer seconds
        Marshal.WriteInt32(p, 112, 0);            // LogFileNameOffset
        Marshal.WriteInt32(p, 116, 120);          // LoggerNameOffset
        return p;
    }
    static void OnRecord(IntPtr rec) {
        // EVENT_RECORD: header 80 bytes, id at 40; UserDataLength at 86; UserData pointer at 96
        ushort id = (ushort)Marshal.ReadInt16(rec, 40);
        int dir;
        if (id == 10 || id == 26 || id == 42 || id == 58) dir = 1;        // send: TCP4, TCP6, UDP4, UDP6
        else if (id == 11 || id == 27 || id == 43 || id == 59) dir = 0;   // receive
        else return;
        if ((ushort)Marshal.ReadInt16(rec, 86) < 8) return;
        IntPtr d = Marshal.ReadIntPtr(rec, 96);
        if (d == IntPtr.Zero) return;
        uint pid = (uint)Marshal.ReadInt32(d, 0), size = (uint)Marshal.ReadInt32(d, 4);
        lock (Totals) {
            long[] t;
            if (!Totals.TryGetValue(pid, out t)) { t = new long[2]; Totals[pid] = t; }
            t[dir] += size; Events++;
        }
        if (!watch.Contains(pid)) return;
        // both ends are in the event; the player is whichever one is not this PC
        int n = id >= 58 || id == 26 || id == 27 ? 16 : 4;
        if ((ushort)Marshal.ReadInt16(rec, 86) < 8 + 2 * n) return;
        string far = Far(d, 8, n) ?? Far(d, 8 + n, n);
        if (far == null) return;
        string key = pid + "|" + far;
        lock (Conns) {
            long[] c;
            if (!Conns.TryGetValue(key, out c)) { c = new long[2]; Conns[key] = c; }
            c[dir] += size;
        }
    }
    static string Far(IntPtr d, int at, int n) {
        byte[] b = new byte[n];
        for (int i = 0; i < n; i++) b[i] = Marshal.ReadByte(d, at + i);
        if (n == 4 && (b[0] == 0 || b[0] == 127 || b[0] >= 224)) return null;
        if (n == 16 && (b[0] == 0xFF || (b[0] == 0 && b[10] != 0xFF))) return null;
        IPAddress ip = new IPAddress(b);
        if (n == 16 && ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
        string s = ip.ToString();
        return local.Contains(s) ? null : s;
    }
    public static void Watch(uint[] pids) {
        HashSet<string> l = new HashSet<string>();
        try {
            foreach (NetworkInterface nic in NetworkInterface.GetAllNetworkInterfaces())
                foreach (UnicastIPAddressInformation u in nic.GetIPProperties().UnicastAddresses) {
                    string a = u.Address.ToString(); int p = a.IndexOf('%'); l.Add(p < 0 ? a : a.Substring(0, p));
                }
            local = l;
        } catch { }
        watch = new HashSet<uint>(pids);
    }
    public static Dictionary<string, long[]> TakeConns() {
        lock (Conns) { Dictionary<string, long[]> c = new Dictionary<string, long[]>(Conns); Conns.Clear(); return c; }
    }
    public static uint Start() {
        IntPtr p = Props();
        ControlTraceW(0, Name, p, 1);             // stop a leftover session
        p = Props();
        uint r = StartTraceW(out session, Name, p);
        if (r != 0) { Status = "StartTrace " + r; return r; }
        Guid g = Provider;
        r = EnableTraceEx2(session, ref g, 1, 4, 0x30, 0, 0, IntPtr.Zero);   // IPv4 + IPv6 keywords
        if (r != 0) { Status = "EnableTrace " + r; Stop(); return r; }
        IntPtr lf = Marshal.AllocHGlobal(512);    // EVENT_TRACE_LOGFILEW (x64, 448 bytes)
        for (int i = 0; i < 512; i++) Marshal.WriteByte(lf, i, 0);
        Marshal.WriteIntPtr(lf, 8, Marshal.StringToHGlobalUni(Name));        // LoggerName
        Marshal.WriteInt32(lf, 28, 0x10000100);   // real time + event record callback
        cb = OnRecord;
        Marshal.WriteIntPtr(lf, 424, Marshal.GetFunctionPointerForDelegate(cb));   // EventRecordCallback
        trace = OpenTraceW(lf);
        if (trace == ulong.MaxValue) { r = (uint)Marshal.GetLastWin32Error(); Status = "OpenTrace " + r; Stop(); return r == 0 ? 1 : r; }
        Status = "running";
        Thread th = new Thread(delegate() { uint e = ProcessTrace(new ulong[] { trace }, 1, IntPtr.Zero, IntPtr.Zero); Status = "ended " + e; });
        th.IsBackground = true; th.Start();
        return 0;
    }
    public static void Stop() { ControlTraceW(session, null, Props(), 1); }
    public static Dictionary<uint, long[]> Take() {
        lock (Totals) { Dictionary<uint, long[]> c = new Dictionary<uint, long[]>(Totals); Totals.Clear(); return c; }
    }
}
'@
$r = [NetEtw]::Start()
if ($r -ne 0) { Set-Content $err ((Get-Date -Format s) + ' ' + [NetEtw]::Status); exit 1 }
if (Test-Path $err) { Remove-Item $err -Force }
$sum = @{}; $con = @{}; $run = [Guid]::NewGuid().ToString('N'); $servers = @(); $next = Get-Date
$enc = New-Object Text.UTF8Encoding($false)
while ([NetEtw]::Status -eq 'running') {
    Start-Sleep -Seconds 3
    try {
        if ((Get-Date) -ge $next) { $servers = @((Get-Content (Join-Path $Panel 'servers.json') -Raw | ConvertFrom-Json).servers); $next = (Get-Date).AddSeconds(30) }
        $owner = @{}
        foreach ($s in $servers) { foreach ($p in @(Get-Process -Name $s.process -ErrorAction SilentlyContinue)) { $owner[[uint32]$p.Id] = $s.id } }
        [NetEtw]::Watch([uint32[]]@($owner.Keys))
        $t = [NetEtw]::Take()
        foreach ($k in $t.Keys) {
            if ($owner.ContainsKey($k)) {
                $id = $owner[$k]; if (-not $sum.ContainsKey($id)) { $sum[$id] = @(0.0, 0.0) }
                $sum[$id][0] += $t[$k][0]; $sum[$id][1] += $t[$k][1]
            }
        }
        $now = Get-Date; $stamp = $now.ToString('s')
        $c = [NetEtw]::TakeConns()
        foreach ($k in $c.Keys) {
            $p = $k.Split('|'); $o = [uint32]$p[0]
            if (-not $owner.ContainsKey($o)) { continue }
            $key = $owner[$o] + '|' + $p[1]
            if (-not $con.ContainsKey($key)) { $con[$key] = @{ s = $owner[$o]; ip = $p[1]; rx = 0.0; tx = 0.0; first = $stamp; last = $stamp } }
            $e = $con[$key]; $e.rx += $c[$k][0]; $e.tx += $c[$k][1]; $e.last = $stamp
        }
        foreach ($k in @($con.Keys)) { if (($now - [DateTime]$con[$k].last).TotalMinutes -gt 5) { $con.Remove($k) } }
        $json = ConvertTo-Json @{ c = @($con.Values); run = $run; at = (Get-Date).ToString('s'); events = [NetEtw]::Events; t = $sum } -Depth 4 -Compress
        [IO.File]::WriteAllText("$out.tmp", $json, $enc); Move-Item "$out.tmp" $out -Force
    } catch { }
}
Set-Content $err ((Get-Date -Format s) + ' ' + [NetEtw]::Status)
[NetEtw]::Stop()
