# Robot RGB-D OneClick

A Windows PowerShell 5.1 tool for taking color JPEG snapshots from two Orbbec Gemini 2 cameras connected to a remote Linux robot running ROS 2 Humble. The script connects over SSH, starts one camera at a time, captures a frame from its ROS image topic, stops the temporary camera launch, and saves the JPEG files to the Windows Desktop.

> **Safety:** Run only while the robot is stationary. Do not use this tool while another application needs exclusive access to either camera. This project sends camera/ROS commands only; it does not command robot motion.

## Features

- One-click launcher (`Robot_RGBD_Capture.cmd`).
- Interactive prompts for robot host, SSH username, camera serial numbers, and ROS setup paths.
- Does not store SSH passwords or device-specific identifiers in the source.
- Captures the front and left cameras sequentially (not synchronized).
- Saves timestamped `rgbd_front_*.jpg` and `rgbd_left_*.jpg` files to the Windows Desktop.
- Uses the ROS 2 image topic and `cv_bridge`/OpenCV to encode JPEG.
- Stops the temporary ROS camera launch started by the script.
- Refuses to run if it detects an existing `orbbec_camera gemini2.launch.py` process, to avoid camera conflicts.

## Requirements

### Windows PC

- Windows PowerShell 5.1.
- OpenSSH Client (`ssh.exe`) available in `PATH`.
- Network access to the robot over SSH.

### Linux robot

- Ubuntu or another Linux distribution with ROS 2 Humble.
- `orbbec_camera` ROS 2 package and its `gemini2.launch.py` launch file.
- Python 3 packages/modules: `rclpy`, `cv_bridge`, `sensor_msgs`, and `cv2` (OpenCV).
- USB-connected Orbbec Gemini 2 cameras, visible under `/sys/bus/usb/devices` with vendor ID `2bc5`.
- SSH account allowed to run the ROS camera launch and access the camera devices.

## Quick start

1. Download or clone this repository to the Windows PC.
2. Make sure the robot is stationary.
3. Stop any manually started Gemini2 ROS launch in its own terminal with `Ctrl+C`. Do not stop unrelated robot services or the ISP service.
4. Double-click `Robot_RGBD_Capture.cmd`.
5. Enter the robot IP/hostname, SSH username, front camera serial, and left camera serial when prompted.
6. Accept the default ROS setup path (`/opt/ros/humble/setup.bash`) or enter the correct path. If the Orbbec package is installed in a workspace overlay, enter that workspace's `install/setup.bash` path when prompted.
7. Enter the SSH password when OpenSSH prompts for it. The password is not saved by this script.

The two timestamped JPEGs are written to the Windows Desktop and opened automatically after a successful capture.

## Finding camera serial numbers

On the robot, source the ROS environment and run:

```bash
ros2 run orbbec_camera list_devices_node
```

Use the `serial` value printed for the front camera and the left camera. Do not use the same serial for both prompts. Only cameras physically connected and detected over USB can be captured.

## Output files

```text
Desktop/
  rgbd_front_YYYYMMDD_HHMMSS_mmm.jpg
  rgbd_left_YYYYMMDD_HHMMSS_mmm.jpg
```

The capture is sequential: the front camera is started, sampled, and stopped before the left camera is started. The images are color JPGs only; this version does not save depth maps, point clouds, or synchronized stereo/RGB-D pairs.

## ROS environment

The script sources `/opt/ros/humble/setup.bash` by default. If `orbbec_camera` is installed in a separate colcon workspace, provide the absolute path to that workspace's `install/setup.bash` at the overlay prompt. The script creates a temporary ROS environment with `ROS_DOMAIN_ID=91` and `ROS_LOCALHOST_ONLY=1` for the capture process.

## Troubleshooting

### Existing Gemini2 launch detected

A matching ROS launch process is already running. Stop the manually started camera launch in its own terminal with `Ctrl+C`, then retry. Do not kill unrelated processes or robot control services.

### USB camera not detected

Check the USB connection and confirm the serial number using `ros2 run orbbec_camera list_devices_node` and `lsusb`. A camera that is unplugged or not enumerated cannot be captured by this script.

### No usable color image received

Check that the camera driver launches successfully, that the camera publishes `/<camera_name>/color/image_raw`, and that the ROS environment includes the required packages. The script prints the tail of the camera launch log when capture fails.

### SSH connection fails

Check the host, username, network route, SSH service, and SSH host-key prompt. The script does not bypass SSH host-key verification.

## Privacy and configuration

No robot IP, SSH username, camera serial number, password, or private workspace path is hard-coded in this public version. Values are requested at runtime. Do not commit personal configuration, robot logs, or captured images to a public repository.

## Limitations

- Designed for ROS 2 Humble and the Orbbec `gemini2.launch.py` interface.
- Captures two cameras sequentially, not at the same instant.
- Saves color JPG only; depth and IR data are not saved.
- The exact camera names (`cam1` and `cam2`) and launch parameters may need adjustment for other robot software stacks.
- Hardware, permissions, and camera-driver behavior vary by robot; this project has not been validated on every platform.

## License

No license is included yet. Add a license only after deciding which terms you want to publish under.
