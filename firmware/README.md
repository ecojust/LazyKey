# LazyKey ESP32 固件（v0.1）

支持 PlayLink 原来的经典 ESP32 DevKitC V4 / ESP32 Dev Module（**不是** ESP32-C3、S3 或 5V 逻辑板），六颗 M12 自复位常开按钮。固件只发送按键编号与手势，**具体快捷键在电脑端网页配置**，更改映射不必重新烧录。

## 接线

每颗按钮的一端分别接以下 GPIO，另一端全部接 ESP32 GND。内部上拉，按下为低电平。不要接 5V/VIN 到 GPIO；若按钮另带灯脚，不要误把灯脚当开关触点。

| 按钮 | GPIO | 正面位置 |
|---|---:|---|
| K1 | 25 | 左上 |
| K2 | 26 | 右上 |
| K3 | 27 | 左中 |
| K4 | 32 | 右中 |
| K5 | 33 | 左下 |
| K6 | 23 | 右下 |

供电与烧录均走开发板原生 Micro-USB（5V）；外接有保护的 USB 电源或移动电源，不自行改装锂电，不在被褥中充电或持续覆盖通电设备。先用万用表确认按钮常开及按下导通，断电接线。

## 从源码本地烧录

安装 Python 3.10+（macOS 推荐 3.11 或 3.12）和固定版本 PlatformIO：

```sh
cd firmware
python3 -m venv .venv
source .venv/bin/activate
python -m pip install platformio==6.1.19
pio device list
pio run -e esp32dev
pio run -e esp32dev -t upload --upload-port /dev/cu.usbserial-0001
pio device monitor --port /dev/cu.usbserial-0001 -b 115200
```

串口需换成实际设备（macOS 例如 `/dev/cu.usbserial-0001`，Windows 如 `COM3`，Windows PowerShell 激活方式 `.venv\Scripts\Activate.ps1`）。若自动复位失败，按住 BOOT，触发上传，出现 Connecting 后按需短按 EN 并松开 BOOT（不同开发板 USB 转串口电路有差异）；不确定时参考开发板说明。

该项目锁定 PlatformIO Espressif32 6.10.0、Arduino 框架（由此平台固定支持 ESP32 Dev Module），不使用额外第三方 Arduino 库。网络下载编译工具包是首次构建必需步骤。

## 合并烧录镜像

GitHub Actions 的 “ESP32 firmware” 工作流在 main/master 固件变更后及手动运行时编译并校验镜像。只有当该运行成功，才从 Actions 对应运行的 Artifacts 下载 `lazykey-esp32dev`（ZIP 内含 .bin 和校验值）；本地也可按以下步骤生成。

已通过 [GitHub Actions 第 1 次构建](https://github.com/ecojust/LazyKey/actions/runs/53083166255) 的 V0.1 工厂镜像：

- [lazykey-esp32dev.bin](releases/v0.1/lazykey-esp32dev.bin)（870,000 字节，0x0 烧录）
- [SHA256SUMS](releases/v0.1/SHA256SUMS)

如果下载预编译镜像，可跳过编译和合并阶段，按下面的 esptool 命令烧录，将路径改为 `releases/v0.1/lazykey-esp32dev.bin`。它已完成编译与校验，尚未实物烧录验证。

源码构建成功后，在上文已激活的 PlatformIO 虚拟环境运行：

```sh
python tools/merge_flash.py
```

脚本检查组件偏移、大小和部分镜像内容，生成 `dist/lazykey-esp32dev.bin` 与 `dist/SHA256SUMS`。这是 4MB ESP32 的 **0x0 工厂烧录镜像**，不是仅应用分区的 `firmware.bin`：

```sh
python -m pip install esptool==4.8.1
python -m esptool --chip esp32 --port /dev/cu.usbserial-0001 write_flash 0x0 dist/lazykey-esp32dev.bin
```

工厂镜像含填充区，可能擦除已有 NVS 配网；升级时优先用 PlatformIO upload，保留已配置的 NVS。不要向不匹配芯片、Flash 容量的开发板写入这个镜像。

## 首次配网和配对

电脑端启动 LazyKey 接收服务；在本机配置网页查看接收服务的 IPv4、端口和随机 token。ESP32 和电脑连接同一个可信局域网（ESP32 使用 2.4GHz Wi-Fi）。不要把端口通过路由器转发到公网。

推荐用交互式 USB 配网脚本（密码和 token 不显示、不通过命令行参数）：

```sh
python tools/provision.py /dev/cu.usbserial-0001
```

默认接收端口 8768；如服务用了其他端口，加 `--port <实际端口>`。脚本会提示 Wi-Fi、电脑内网 IPv4、接收 token，经确认后存入 NVS 并重启。运行前关闭其他串口监视器。

也可以用 115200 8N1、发送 LF（或 CRLF）的串口终端逐行输入：

```text
ssid 家里 Wi-Fi 名称
pass <Wi-Fi密码>
host 192.168.1.50
port 8768
token <电脑端生成的随机token>
show
save
```

`show` 只显示 SSID、主机、端口、连接状态与已设置标记，不显示密码/token。终端本身可能开启了本地回显，请不要在公开终端或共享日志输入凭据。修改必须经 `save` 生效；`discard` 丢弃暂存修改；`clear CONFIRM` 清除 LazyKey NVS 后重启，此操作需重新配网。Wi-Fi 密码与 token 存放在 ESP32 NVS，未启用硬件加密，不应让不可信的人获取设备。

## 协议

每次有效物理动作向 `http://<内网IPv4>:8768/v1/button` 发送一次 HTTP POST：

```json
{"device":"esp32-001122334455","button":1,"event":"tap","id":"ed8c859ab2cad18d-00000001"}
```

HTTP 头 `Content-Type: application/json`，`X-LazyKey-Token: <随机token>`（32–128 个字母、数字、下划线或连字符）。host 只能是 RFC1918 私有 IPv4；不跟随重定向、不支持任意命令、URL 或 shell。HTTP 没有加密，token 只能防普通未配对请求，不能防局域网内流量窃听/中间人；只在自己的可信 Wi-Fi 中使用，并可在电脑端轮换 token 后重配对。

- 按键去抖 30ms；短按在稳定松开触发；稳定按下 650ms 触发一次长按、随后松开不再短按。
- 开机按住、离线按住、断线期间的按键在松开前不会触发。队列最多 8 条；网络线程有超时，超时或任意非 2xx 响应即清队列，无重试，不把旧操作补发。
- 每次启动生成随机 boot nonce + 递增序号标识动作；电脑端应按 device + id 去重。
- 串口显示发送成功（服务返回 2xx）或丢弃结果；不代表操作系统一定成功执行快捷键，以电脑端状态页及真实效果为准。

## 验证

无需 ESP32 的按钮状态机测试：

```sh
c++ -std=c++11 -Wall -Wextra -Werror -Iinclude test/button_state_test.cpp -o /tmp/lazykey-button-test
/tmp/lazykey-button-test
```

烧录后先用安全、可观察的本机测试窗口验证 K1–K6；核对短按、长按、释放都不重复，关闭电脑服务或 Wi-Fi 后按键不补发；重启检查保存的 Wi-Fi/接收端配置。实际开发板、路由器、电源和电脑快捷键权限必须实机验证，软件模拟不能替代。

来源：PlayLink [M12 机械设计/BOM](https://github.com/ecojust/PlayLink/tree/master/reference/joystick-design) 与 [手柄固件说明](https://github.com/ecojust/PlayLink/tree/master/playlink-joystick)，ESP32 新项目沿用板和 M12 按钮，但使用独立协议。
