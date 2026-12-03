# Robot RGB-D OneClick - Windows PowerShell 5.1
# Captures one color JPEG from each of two Orbbec cameras over SSH/ROS 2.
# Run only when the robot is stationary and both cameras are available for testing.

$ErrorActionPreference = 'Stop'

function Read-RequiredValue([string]$Prompt) {
    while ($true) {
        $value = (Read-Host $Prompt).Trim()
        if ($value) { return $value }
        Write-Host 'This value is required.' -ForegroundColor Yellow
    }
}

Write-Host ''
Write-Host 'Robot RGB-D OneClick: front + left color capture' -ForegroundColor Cyan
Write-Host 'The robot must be stationary. Stop any existing manual Gemini2 launch first.' -ForegroundColor Yellow
Write-Host 'SSH passwords are requested by OpenSSH and are not saved by this script.'
Write-Host ''

$RobotHost = Read-RequiredValue 'Robot IP address or hostname'
$RobotUser = Read-RequiredValue 'SSH username'
$FrontSerial = Read-RequiredValue 'Front camera USB serial number'
$LeftSerial = Read-RequiredValue 'Left camera USB serial number'
if ($FrontSerial -eq $LeftSerial) {
    throw 'The front and left camera serial numbers must be different.'
}

$RosSetup = Read-Host 'ROS 2 setup.bash path [/opt/ros/humble/setup.bash]'
if (-not $RosSetup.Trim()) { $RosSetup = '/opt/ros/humble/setup.bash' }
$OverlaySetup = Read-Host 'Optional workspace overlay setup.bash path (leave blank if not needed)'

if ($RobotHost -match '[\s''"]' -or $RobotHost -match '^[-]') {
    throw 'Invalid host value. Enter an IP address or hostname only.'
}
if ($RobotUser -match '[\s@''"]' -or $RobotUser -match '^[-]') {
    throw 'Invalid SSH username.'
}
if ($FrontSerial -match '[\s''"]' -or $LeftSerial -match '[\s''"]') {
    throw 'Camera serial numbers must not contain spaces or quote characters.'
}

if (-not (Get-Command ssh.exe -ErrorAction SilentlyContinue)) {
    throw 'OpenSSH client (ssh.exe) was not found. Install the Windows OpenSSH Client feature.'
}

$Desktop = [Environment]::GetFolderPath('Desktop')
$Stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$Paths = @{
    front = Join-Path $Desktop "rgbd_front_$Stamp.jpg"
    left  = Join-Path $Desktop "rgbd_left_$Stamp.jpg"
}

$Python = @'
import base64
import json
import os
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import cv2
import rclpy
from cv_bridge import CvBridge
from sensor_msgs.msg import Image
from rclpy.qos import qos_profile_sensor_data
from rclpy.signals import SignalHandlerOptions

config = json.loads(base64.b64decode(os.environ['RGBD_CONFIG_B64']).decode('utf-8'))
CAMERAS = [
    ('cam1', config['front_serial'], 'front'),
    ('cam2', config['left_serial'], 'left'),
]


def status(message):
    print(message, file=sys.stderr, flush=True)


def stop_signal(signum, frame):
    raise KeyboardInterrupt


signal.signal(signal.SIGTERM, stop_signal)
signal.signal(signal.SIGHUP, stop_signal)


def stop_launch(proc):
    if proc.poll() is None:
        try:
            proc.send_signal(signal.SIGINT)
            proc.wait(timeout=12)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                proc.wait(timeout=4)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                proc.wait(timeout=4)
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass


def connected_serials():
    found = set()
    for dev in Path('/sys/bus/usb/devices').glob('*'):
        try:
            if (dev / 'idVendor').read_text().strip().lower() == '2bc5':
                found.add((dev / 'serial').read_text().strip())
        except OSError:
            continue
    return found


def manual_driver_active():
    # Avoid launching a second copy over an existing Gemini2 camera launch.
    for path in Path('/proc').glob('[0-9]*/cmdline'):
        try:
            args = path.read_bytes().split(b'\0')
        except OSError:
            continue
        if b'launch' in args and b'orbbec_camera' in args and b'gemini2.launch.py' in args:
            return True
    return False


def capture(name, serial, label):
    if serial not in connected_serials():
        raise RuntimeError('USB camera not detected for ' + label + ': ' + serial)

    args = [
        'ros2', 'launch', 'orbbec_camera', 'gemini2.launch.py',
        'camera_name:=' + name,
        'serial_number:=' + serial,
        'enable_color:=true',
        'enable_depth:=true',
        'enable_point_cloud:=false',
        'enable_colored_point_cloud:=false',
        'publish_tf:=false',
        'sync_mode:=standalone',
    ]
    if name == 'cam1':
        args.append('enable_ir:=false')

    status('Starting ' + label + ' camera')
    with tempfile.TemporaryFile(mode='w+b') as log:
        proc = subprocess.Popen(
            args,
            stdout=log,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        node = None
        try:
            node = rclpy.create_node('rgbd_snapshot_' + name)
            bridge = CvBridge()
            result = None
            first_frame = None

            def callback(msg):
                nonlocal result, first_frame
                now = time.monotonic()
                if first_frame is None:
                    first_frame = now
                if now - first_frame < 1.0 or result is not None:
                    return
                image = bridge.imgmsg_to_cv2(msg, 'bgr8')
                ok, encoded = cv2.imencode(
                    '.jpg', image,
                    [cv2.IMWRITE_JPEG_QUALITY, 95],
                )
                if not ok:
                    raise RuntimeError('JPEG encoding failed')
                result = encoded.tobytes()
                status(f'Captured {label}: {msg.width}x{msg.height}, {len(result)} bytes')

            node.create_subscription(
                Image,
                '/' + name + '/color/image_raw',
                callback,
                qos_profile_sensor_data,
            )
            deadline = time.monotonic() + 40
            while result is None and rclpy.ok() and time.monotonic() < deadline:
                if proc.poll() is not None:
                    raise RuntimeError('Camera launch exited with code ' + str(proc.returncode))
                rclpy.spin_once(node, timeout_sec=0.5)
            if result is None:
                raise RuntimeError('No usable color image received before timeout')
            print('RGBD|' + label + '|' + base64.b64encode(result).decode('ascii'), flush=True)
        except Exception:
            log.seek(0, os.SEEK_END)
            log.seek(max(0, log.tell() - 8000))
            status(log.read().decode('utf-8', errors='replace'))
            raise
        finally:
            try:
                if node is not None:
                    node.destroy_node()
            finally:
                stop_launch(proc)
                status('Stopped test driver: ' + name)


def main():
    if manual_driver_active():
        status('An existing Gemini2 ROS launch was detected. Stop that launch in its own terminal, then retry.')
        return 2

    # Isolate this temporary capture session from the robot's normal ROS graph.
    os.environ['ROS_DOMAIN_ID'] = '91'
    os.environ['ROS_LOCALHOST_ONLY'] = '1'
    rclpy.init(signal_handler_options=SignalHandlerOptions.NO)
    failed = False
    try:
        for name, serial, label in CAMERAS:
            try:
                capture(name, serial, label)
            except Exception as exc:
                failed = True
                status('FAILED ' + label + ': ' + str(exc))
            time.sleep(1)
    finally:
        if rclpy.ok():
            rclpy.shutdown()
    return int(failed)


if __name__ == '__main__':
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        status('Capture interrupted.')
        sys.exit(130)
'@

$Config = @{
    front_serial = $FrontSerial
    left_serial = $LeftSerial
} | ConvertTo-Json -Compress
$ConfigB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Config))
$PythonB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Python.Replace("`r`n", "`n")))
$RosSetupB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($RosSetup))
$OverlaySetupB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($OverlaySetup))

$Remote = "bash -lc 'set -o pipefail; ROS_SETUP=`$(printf %s $RosSetupB64 | base64 -d); source `"`$ROS_SETUP`" || exit 20; OVERLAY_SETUP=`$(printf %s $OverlaySetupB64 | base64 -d); if [ -n `"`$OVERLAY_SETUP`" ]; then source `"`$OVERLAY_SETUP`" || exit 21; fi; export RGBD_CONFIG_B64=$ConfigB64; printf %s $PythonB64 | base64 -d | python3 -'"
$Saved = @{}
$SshExit = 255

try {
    $OldPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & ssh.exe -T -o ConnectTimeout=10 -o ServerAliveInterval=10 -o ServerAliveCountMax=3 "$RobotUser@$RobotHost" $Remote | ForEach-Object {
        $Line = [string]$_
        if ($Line.StartsWith('RGBD|')) {
            $Parts = $Line.Split('|', 3)
            if ($Parts.Count -eq 3 -and $Paths.ContainsKey($Parts[1])) {
                $Label = $Parts[1]
                try {
                    $Bytes = [Convert]::FromBase64String($Parts[2])
                    if ($Bytes.Length -lt 4 -or $Bytes[0] -ne 255 -or $Bytes[1] -ne 216 -or $Bytes[$Bytes.Length-2] -ne 255 -or $Bytes[$Bytes.Length-1] -ne 217) {
                        throw 'Invalid JPEG data.'
                    }
                    [IO.File]::WriteAllBytes($Paths[$Label], $Bytes)
                    $Saved[$Label] = $true
                    Write-Host ('Saved: ' + $Paths[$Label]) -ForegroundColor Green
                } catch {
                    Write-Host ('Save failed: ' + $_.Exception.Message) -ForegroundColor Red
                }
            }
        } elseif ($Line) {
            Write-Host $Line
        }
    }
    $SshExit = $LASTEXITCODE
} finally {
    if ($null -ne $OldPreference) { $ErrorActionPreference = $OldPreference }
}

foreach ($Label in @('front', 'left')) {
    if ($Saved.ContainsKey($Label)) {
        try { Invoke-Item -LiteralPath $Paths[$Label] } catch { Write-Warning $_.Exception.Message }
    }
}

if ($SshExit -ne 0 -or $Saved.Count -ne 2) {
    Write-Host "Capture incomplete. Saved $($Saved.Count) of 2. SSH exit: $SshExit" -ForegroundColor Red
    exit 1
}
Write-Host 'Both photos saved to the Windows Desktop.' -ForegroundColor Green
exit 0
