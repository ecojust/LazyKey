# LazyKey Desktop 0.1

独立 macOS 语音助手，不依赖 ESP32。第一版采用 SwiftUI 原生界面，以便直接使用 Apple Speech / AVFoundation、菜单栏和 Carbon 全局快捷键。现有 host 和 firmware 未修改。

## 使用

1. 下载 GitHub Actions 中 Desktop build 的 `LazyKey-macOS` 构建产物，解压两层 ZIP 后将 LazyKey.app 拖入 Applications。原型采用 ad-hoc 签名、尚未公证；若 macOS 阻止打开，请先检查来源，使用系统设置的「仍要打开」进行确认。也可以在自己的 Mac 编译。
2. 在设置中点击「复制登录命令」，在终端粘贴并运行，按 OpenCode 提示登录模型提供商。模型 ID 可在设置中填写，空白使用 OpenCode 自身默认。不会自动配置账号、读取用户令牌或绕过权限。
3. 指定项目文件夹。默认规划模式；执行模式每次提交会弹出本地确认，OpenCode 不带 `--auto`，额外权限请求不会自动批准。
4. Ctrl+Option+F8 开始录制，再按一次结束并提交；长按任一注册键取消录音、停止任务或播报。F9 新会话、F10 停止、F11 预设指令，设置中可以自定义。
5. 第一次录音需系统麦克风和语音识别授权。默认只使用设备内识别，某些 Mac/语言模型不可用时可以选择明确允许 Apple 联网识别，或使用文字输入。聊天结果可用中文系统语音播报。
6. 手机遥控可选：在 Mac 设置中填写实际私有 IPv4，打开遥控，手机在同一可信 Wi-Fi 打开显示的 HTTP 地址，手工输入当次配对码。支持手机键盘语音听写后发送规划指令、遥控 Mac 麦克风、停止和新建会话。无加密 HTTP，仅限可信局域网，不可做公网端口映射。关闭或重启会撤销配对码。远程不支持执行模式。

## 构建

```sh
xcode-select --install
# 需要 Node/NPM 以获取固定版本 OpenCode 原生二进制
bash desktop/build.sh
open desktop/dist/LazyKey.app
```

固定引擎 opencode-ai 1.19.6 的官方平台 npm 包，构建阶段下载，不要求用户预装 OpenCode。macOS 13+。当前工作流构建 Apple Silicon，Intel 可在对应 Mac 本地构建。测试覆盖快捷键时序、CLI 参数边界、事件解析、设置和局域网地址限制。

## 当前边界

- 非交互运行使用 OpenCode CLI JSON 事件而非自写 AI agent；保留同项目会话继续和停止操作。
- 仍需要实际 Mac 验证麦克风授权、语音识别、系统热键、播报以及手机真实联网。
- 执行模式遇到额外权限请求由 OpenCode 自身拒绝/处理，后续可通过完整 SDK 实现交互审批。
