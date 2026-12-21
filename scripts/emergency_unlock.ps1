#Requires -Version 5.1
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class RtssEmergencyTool {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    [DllImport("advapi32.dll", SetLastError = true)]
    public static extern IntPtr OpenThreadWaitChainSession(uint Flags, IntPtr callback);

    [DllImport("advapi32.dll", SetLastError = true)]
    public static extern bool GetThreadWaitChain(
        IntPtr WctHandle, IntPtr Context, uint Flags, uint ThreadId,
        ref uint NodeCount, IntPtr NodeInfoArray, out int IsCycle);

    [DllImport("advapi32.dll")]
    public static extern void CloseThreadWaitChainSession(IntPtr WctHandle);

    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);

    public static uint FindAccessHookOwnerPid(uint tid, out string mutexName) {
        mutexName = "";
        IntPtr session = OpenThreadWaitChainSession(0, IntPtr.Zero);
        if (session == IntPtr.Zero) return 0;
        int nodeSize = 280;
        IntPtr buf = Marshal.AllocHGlobal(nodeSize * 16);
        try {
            uint count = 16;
            int isCycle = 0;
            if (!GetThreadWaitChain(session, IntPtr.Zero, 7, tid, ref count, buf, out isCycle)) return 0;
            bool sawAccessHook = false;
            for (int i = 0; i < count; i++) {
                IntPtr ptr = IntPtr.Add(buf, i * nodeSize);
                int objType = Marshal.ReadInt32(ptr, 0);
                if (objType == 3) { // Mutex
                    string name = Marshal.PtrToStringUni(IntPtr.Add(ptr, 8), 128).TrimEnd('\0');
                    if (name.IndexOf("Access_Hook_", StringComparison.OrdinalIgnoreCase) >= 0) {
                        sawAccessHook = true;
                        mutexName = name;
                    }
                } else if (objType == 8 && sawAccessHook) { // Thread owning the mutex
                    return (uint)Marshal.ReadInt32(ptr, 8);
                }
            }
            return 0;
        } finally {
            Marshal.FreeHGlobal(buf);
            CloseThreadWaitChainSession(session);
        }
    }
}
"@

function Read-YesNo([string]$Prompt) {
    while ($true) {
        $ans = (Read-Host "$Prompt (y/n)").Trim().ToLowerInvariant()
        if ($ans -eq "y") { return $true }
        if ($ans -eq "n") { return $false }
        Write-Host "  [!] 请输入 y（是）或 n（否）。" -ForegroundColor Yellow
    }
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  RTSS 死锁紧急解锁 & 屏幕外窗口拉回工具" -ForegroundColor Cyan
function Read-YesNo([string]$Prompt) {
    while ($true) {
        $ans = (Read-Host "$Prompt (y/n)").Trim().ToLowerInvariant()
        if ($ans -eq "y") { return $true }
        if ($ans -eq "n") { return $false }
        Write-Host "  [!] 请输入 y（是）或 n（否）。" -ForegroundColor Yellow
    }
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

# ---------- 步骤 1：扫描 Access_Hook 死锁 ----------
Write-Host "[1/2] 正在扫描是否存在 RTSS Access_Hook 全局锁死..." -ForegroundColor Yellow

$hungProcs = Get-Process | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero -and -not $_.Responding }
$culpritPids = New-Object System.Collections.Generic.HashSet[uint32]

if ($hungProcs) {
    foreach ($p in $hungProcs) {
        [uint32]$wpid = 0
        $tid = [RtssEmergencyTool]::GetWindowThreadProcessId($p.MainWindowHandle, [ref]$wpid)
        if ($tid -ne 0) {
            $mName = ""
            $ownerPid = [RtssEmergencyTool]::FindAccessHookOwnerPid($tid, [ref]$mName)
            if ($ownerPid -ne 0) {
                $owner = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue
                $ownerName = if ($owner) { $owner.Name } else { "Unknown" }
                Write-Host ("  [发现死锁] {0} (PID {1}) 卡死在锁 {2}，持锁进程：{3} (PID {4})" -f $p.Name, $p.Id, $mName, $ownerName, $ownerPid) -ForegroundColor Red
                [void]$culpritPids.Add($ownerPid)
            }
        }
    }
}

if ($culpritPids.Count -gt 0) {
    foreach ($cpid in $culpritPids) {
        $cp = Get-Process -Id $cpid -ErrorAction SilentlyContinue
        if ($cp) {
            if (Read-YesNo ("是否立即结束持锁卡死进程 {0} (PID {1}) 以解锁系统？" -f $cp.Name, $cp.Id)) {
                Stop-Process -Id $cp.Id -Force -ErrorAction SilentlyContinue
                Write-Host ("  [OK] 已结束 {0} (PID {1})，等待 2 秒检查恢复情况..." -f $cp.Name, $cp.Id) -ForegroundColor Green
                Start-Sleep -Seconds 2
            }
        }
    }
} else {
    Write-Host "  [OK] 未检测到 Access_Hook 死锁。" -ForegroundColor Green
}

# ---------- 步骤 2：扫描卡在屏幕外 (-32000,-32000) 的可见窗口 ----------
Write-Host ""
Write-Host "[2/2] 正在扫描卡在屏幕外（有图标没画面）的窗口..." -ForegroundColor Yellow

$offscreen = @()
foreach ($p in (Get-Process | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero })) {
    $h = $p.MainWindowHandle
    $vis = [RtssEmergencyTool]::IsWindowVisible($h)
    $min = [RtssEmergencyTool]::IsIconic($h)
    if ($vis -and -not $min) {
        $rect = New-Object RtssEmergencyTool+RECT
        if ([RtssEmergencyTool]::GetWindowRect($h, [ref]$rect)) {
            if ($rect.Left -lt -10000 -or $rect.Top -lt -10000 -or $rect.Left -gt 15000 -or $rect.Top -gt 15000) {
                $offscreen += [PSCustomObject]@{
                    Proc  = $p
                    Handle = $h
                    Left  = $rect.Left
                    Top   = $rect.Top
                    W     = ($rect.Right - $rect.Left)
                    H     = ($rect.Bottom - $rect.Top)
                }
            }
        }
    }
}

if ($offscreen.Count -gt 0) {
    foreach ($item in $offscreen) {
        Write-Host ("  [发现异常窗口] {0} ({1}) 坐标=({2},{3}) 尺寸={4}x{5}" -f $item.Proc.Name, $item.Proc.MainWindowTitle, $item.Left, $item.Top, $item.W, $item.H) -ForegroundColor Yellow
        if (Read-YesNo ("是否将 [{0}] 拉回主屏？" -f $item.Proc.Name)) {
            $newW = if ($item.W -lt 800) { 1200 } else { $item.W }
            $newH = if ($item.H -lt 600) { 800 } else { $item.H }
            [void][RtssEmergencyTool]::ShowWindow($item.Handle, 9) # SW_RESTORE
            [void][RtssEmergencyTool]::SetWindowPos($item.Handle, [IntPtr]::Zero, 120, 80, $newW, $newH, 0x0040) # SWP_SHOWWINDOW
            [void][RtssEmergencyTool]::SetForegroundWindow($item.Handle)
            Write-Host ("  [OK] 已将 {0} 拉回主屏 (120, 80) 尺寸 {1}x{2}" -f $item.Proc.Name, $newW, $newH) -ForegroundColor Green
        }
    }
} else {
    Write-Host "  [OK] 未发现卡在屏幕外的异常窗口。" -ForegroundColor Green
}

Write-Host ""
Write-Host "检查完毕。" -ForegroundColor Cyan
for ($i = 3; $i -ge 1; $i--) {
    Write-Host ("`r  窗口将在 {0} 秒后自动关闭..." -f $i) -NoNewline -ForegroundColor Gray
    Start-Sleep -Seconds 1
}
Write-Host ""
