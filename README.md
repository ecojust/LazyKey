# LazyKey

**冬天不出被窝，也能控制电脑。**  
基于 ESP32 的六键局域网快捷键遥控器。沿用 [PlayLink](https://github.com/ecojust/PlayLink) 现有硬件，按键功能由电脑上的网页配置，不需要为每个快捷键重新烧录。

## 独立桌面助手（新）

[LazyKey Desktop](desktop/README.md)：macOS 语音控制、内置 OpenCode、全局快捷键与可选手机遥控。无需 ESP32，原硬件版仍可独立使用。

![LazyKey V1 设备设计图](hardware/lazykey-v1-design.png)

## V1 设计

**新版紧凑外壳：** [Compact 四键 / 六键设计](hardware/compact/README.md)，分别减小投影面积 36.7% / 21.7%，原固件通用。

- 经典 ESP32 DevKitC V4，六颗 M12 常开自复位按键，2×3 排列。
- 默认 Compact 四键，每键短按①、短按②（交替切换）、长按分别绑定，合计 12 个快捷动作；可切换六键（18 个动作）；长按阈值 650 ms。
- 72×118×33 mm 两件式外壳，Micro-USB 供电与烧录。
- 电脑端配置支持组合键、打开 App、打开网页；无需云服务。
- 当前系统执行器支持 macOS；Windows 和 Linux 可用模拟模式验证接收和配置，尚未实现实际键盘执行。

[硬件清单、接线图与外壳尺寸](hardware/README.md) · [可编辑 SVG](hardware/lazykey-v1-design.svg) · [OpenSCAD 试装模型](hardware/enclosure.scad)

## 快速开始（Mac）

### 1. 启动电脑端

需要 Python 3.10+，运行时不需要额外 Python 依赖。

```sh
python3 host/lazykey.py --dry-run
```

浏览器打开 **http://127.0.0.1:8767/**。复制配置页提供的电脑内网 IP 和配对 token。默认四键布局，每键可设置中文名称、交替短按①/②与长按动作；也可切换六键模式，保存即时生效。默认所有动作均未配置。

配置网页只监听本机。设备事件端口默认 8768；可用 `--listen 192.168.1.50` 改为绑定电脑的实际可信内网 IP。电脑须处于唤醒状态，且 ESP32 与电脑在互通的同一 2.4 GHz Wi-Fi / 局域网。

### 2. 接线与烧录

| 按键 | GPIO |
| --- | --- |
| K1 | 25 |
| K2 | 26 |
| K3 | 27 |
| K4 | 32 |
| K5 | 33 |
| K6 | 23 |

每颗常开按钮一端接相应 GPIO，另一端接 GND；固件使用内部上拉。不连接 5V 到 GPIO。断电完成接线。

按 [固件说明](firmware/README.md) 安装 PlatformIO、编译上传（或直接下载 [V0.1 合并烧录镜像](firmware/releases/v0.1/lazykey-esp32dev.bin)），然后运行 USB 配网脚本：

```sh
cd firmware
# 在固件说明中创建并激活 .venv 后执行
python tools/provision.py /dev/cu.usbserial-0001
```

把串口改成 `pio device list` 显示的实际设备。交互输入 Wi-Fi 名称、密码、电脑 IP 和网页显示的 token。设备重启后即可发送按键事件。

### 3. 配置与验证

先在模拟模式下按每颗键，观察网页事件记录，确认短按、长按分别正确。示例绑定：K1 打开 https://chatgpt.com/，K2 Enter，K3 Esc，K4 Cmd+Tab，其他按需选择。实际 ChatGPT 快捷键请以你客户端的设置为准。

确认后退出模拟模式，重新启动：

```sh
python3 host/lazykey.py
```

首次发送系统键盘时，在 macOS「系统设置 → 隐私与安全性 → 辅助功能」中授权实际运行程序（如 Terminal），并根据提示允许自动化访问 System Events。短按②选择重复短按①时，每次短按执行同一动作；长按不改变切换状态。切换状态是本地计数，不读取应用状态，保存或重启后从①开始。快捷键作用于前台应用，打开 App 使用其 Bundle ID（例如 Safari 为 `com.apple.Safari`）。

## 目录

- `hardware/`：设计图、BOM、接线、尺寸和试装外壳。
- `firmware/`：ESP32 Arduino/PlatformIO 固件、配网脚本、烧录说明和按钮单元测试。
- `host/`：电脑接收服务与本地配置网页。
- `tests/`：真实 localhost HTTP 接口、权限和动作路由测试。

## 安全与测试边界

只通过经配对的设备发送固定编号和按键动作，不提供任意远程 shell。局域网 HTTP 未加密，仅适用于可信家庭网络，不开放公网端口；配对凭据保存在本机和 ESP32，不应提交 Git。默认无动作、离线不补发，避免连接恢复时突然执行旧快捷键。设备使用合格的外部 USB 电源或保护型成品移动电源，不改装锂电；勿在被褥中充电或长时间覆盖通电设备。

运行电脑端测试：

```sh
python3 -m unittest discover -s tests -v
```

实物尺寸、外壳试装、ESP32 串口烧录与 macOS 辅助功能授权需要在用户实际设备上验证。
