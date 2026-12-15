# Real mouse clicks for the in-game test (copied from FishingSpotInfo; tests/tools/uitest.sh starts it). "move" only moves the cursor.
# The test Lua writes (42.23.0+: Zomboid/mod_storage/bettergasstation/, the mod's getFileWriter storage; before: Zomboid/Lua/) bgs_click_req.txt = "<id> <left|right|aim|release> <x> <y> <screenW> <screenH>"
# ("aim" moves the cursor there and holds left Ctrl, the Aim key, until "release")
# (pixels in getCore():getScreenWidth/Height space, scaled to the window client size); this clicks there
# with the real mouse (the cursor moves, then goes back) and
# writes bgs_click_done.txt = "<id> <ok|error text>". Only the test game of this project is
# touched: the ProjectZomboid64.exe whose command line has this project's -cachedir.
# Exits when that game is gone (after it was seen), $TimeoutSec after the game appeared, or when
# uitest.sh stops it after `pzt live` returns.
param([string]$EnvDir, [int]$TimeoutSec = 900)

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class BgsInput {
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, UIntPtr e);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint f, UIntPtr e);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L; public int T; public int R; public int B; }
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
"@

# physical pixels everywhere: without this, Windows display scaling (125% here) maps the client
# point and the cursor through a scale the DPI-aware game does not use
[void][BgsInput]::SetProcessDPIAware()

$luaDir = Join-Path $EnvDir "Zomboid\mod_storage\bettergasstation"
New-Item -ItemType Directory -Force $luaDir | Out-Null
$req = Join-Path $luaDir "bgs_click_req.txt"
$done = Join-Path $luaDir "bgs_click_done.txt"
$cacheDir = (Join-Path $EnvDir "Zomboid")
Remove-Item $req, $done -ErrorAction SilentlyContinue

function Find-Game {
    Get-CimInstance Win32_Process -Filter "Name='ProjectZomboid64.exe'" |
        Where-Object { $_.CommandLine -and $_.CommandLine.Contains("-cachedir=$cacheDir") } |
        Select-Object -First 1
}

$start = Get-Date
$seen = $false
$lastId = ""
while (((Get-Date) - $start).TotalSeconds -lt $TimeoutSec) {
    $game = Find-Game
    # the timeout counts from the game start: pzt may first wait for the machine-wide lock
    if ($game -and -not $seen) { $start = Get-Date }
    if ($game) { $seen = $true } elseif ($seen) { break }
    if ($game -and (Test-Path $req)) {
        $line = (Get-Content $req -TotalCount 1 -ErrorAction SilentlyContinue)
        if ($line) {
            $parts = $line.Trim() -split '\s+'
            if ($parts.Count -eq 6 -and $parts[0] -ne $lastId) {
                $lastId = $parts[0]
                $result = "ok"
                try {
                    $hwnd = (Get-Process -Id $game.ProcessId).MainWindowHandle
                    if ($hwnd -eq [IntPtr]::Zero) { throw "no game window" }
                    $old = New-Object BgsInput+POINT
                    [void][BgsInput]::GetCursorPos([ref]$old)
                    if ([BgsInput]::GetForegroundWindow() -ne $hwnd) {
                        # ALT tap lets a background process take the foreground. Only while the
                        # game is not in front: a lone ALT in the game window opens the window
                        # menu mode, which eats the next click
                        [BgsInput]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
                        [BgsInput]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
                        [void][BgsInput]::ShowWindow($hwnd, 9)
                        [void][BgsInput]::SetForegroundWindow($hwnd)
                        Start-Sleep -Milliseconds 200
                    }
                    if ([BgsInput]::GetForegroundWindow() -ne $hwnd) { throw "game window not in front" }
                    $rc = New-Object BgsInput+RECT
                    [void][BgsInput]::GetClientRect($hwnd, [ref]$rc)
                    $sx = ($rc.R - $rc.L) / [double]$parts[4]; $sy = ($rc.B - $rc.T) / [double]$parts[5]
                    $p = New-Object BgsInput+POINT
                    $p.X = [int]([double]$parts[2] * $sx); $p.Y = [int]([double]$parts[3] * $sy)
                    [void][BgsInput]::ClientToScreen($hwnd, [ref]$p)
                    if ($parts[1] -eq "release") {
                        # end of an "aim": let go of Ctrl, cursor back
                        [BgsInput]::keybd_event(0xA2, 0x1D, 2, [UIntPtr]::Zero)
                        $script:aiming = $false
                        if ($script:aimOld) { [void][BgsInput]::SetCursorPos($script:aimOld.X, $script:aimOld.Y) }
                        throw "released"
                    }
                    [void][BgsInput]::SetCursorPos($p.X, $p.Y)
                    Start-Sleep -Milliseconds 300
                    if ($parts[1] -eq "move") { throw "moved" }
                    if ($parts[1] -eq "aim") {
                        # hold left Ctrl (the default Aim key) with the cursor here until "release"
                        if (-not $script:aiming) { $script:aimOld = $old }
                        [BgsInput]::keybd_event(0xA2, 0x1D, 0, [UIntPtr]::Zero)
                        $script:aiming = $true
                        throw "aiming"
                    }
                    if ($parts[1] -eq "right") { $down = 0x0008; $up = 0x0010 } else { $down = 0x0002; $up = 0x0004 }
                    [BgsInput]::mouse_event($down, 0, 0, 0, [UIntPtr]::Zero)
                    Start-Sleep -Milliseconds 80
                    [BgsInput]::mouse_event($up, 0, 0, 0, [UIntPtr]::Zero)
                    Start-Sleep -Milliseconds 300
                    [void][BgsInput]::SetCursorPos($old.X, $old.Y)
                    $result = "ok screen $($p.X),$($p.Y) scale $sx"
                } catch {
                    $msg = $_.Exception.Message
                    if ($msg -eq "aiming" -or $msg -eq "released" -or $msg -eq "moved") { $result = "ok $msg screen $($p.X),$($p.Y)" }
                    else { $result = "error $msg" }
                }
                Set-Content -Path $done -Value "$lastId $result" -Encoding ascii
                Write-Output "[clicker] $line -> $result"
            }
        }
    }
    Start-Sleep -Milliseconds 200
}
# never leave Ctrl held down
if ($script:aiming) { [BgsInput]::keybd_event(0xA2, 0x1D, 2, [UIntPtr]::Zero) }
Write-Output "[clicker] exit"
