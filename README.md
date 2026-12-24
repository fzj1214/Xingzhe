# 醒着

> **Windows 11 x64** 也可使用[Windows 托盘版](windows/README.md)，支持定时防休眠、屏幕常亮、合盖控制和可调的低电量保护。下文介绍 macOS 版。

一键让 Mac 保持唤醒的菜单栏小工具，为 Apple 芯片原生编译（arm64），界面全中文。
思路参考开源项目 [Macchiato](https://github.com/ObservedObserver/Macchiato)（Apache-2.0），代码重写。

## 功能

- **点一下杯子（总开关）**：开启防休眠，默认仅阻止系统空闲休眠（后台任务继续运行，屏幕仍可按系统设置自动熄灭，合盖仍会休眠）；再点一下恢复正常。菜单栏上开启时杯子会冒热气。
- **持续时间**：30 分钟、1 小时、2 小时、4 小时、8 小时或不限；杯子外圈显示剩余时间，到点自动恢复休眠。
- **唤醒选项（开启总开关后生效，两项彼此独立）**：
  - **屏幕常亮**：开盖或接外接显示器时不自动熄灭；合上笔记本盖子后内置屏幕仍会熄灭。
  - **合盖不休眠**：合盖后熄屏，后台任务继续运行（不需要同时开屏幕常亮）。第一次打开时请你授权一次，之后切换不再要密码。
- **安全兜底**：
  - 电池供电且电量低于 20% 时自动恢复休眠（可在设置里关掉）；
  - 关闭开关、计时结束、退出程序时都会恢复系统睡眠；
  - 程序崩溃或被强制退出时，看门进程会在 2 秒内恢复系统睡眠；下次启动时还会再检查一遍。
- **设置菜单**（右上角齿轮）：低电量保护、菜单栏显示剩余时间、登录时自动打开、移除合盖授权、关于、退出。

## 「合盖不休眠」是怎么做到的

阻止空闲睡眠用的是 IOKit 电源断言，不需要任何权限；但合上屏幕仍会睡，只有 `pmset -a disablesleep 1` 能关掉，而它必须以 root 运行。

原版 Macchiato 为此装一个经 SMAppService 注册的系统级助手，需要开发者签名才能注册成功，这大概也是它的发布包在别的机器上用不了的原因。「醒着」改为请你授权一次：在 `/etc/sudoers.d/xingzhe` 写入一条只放行下面两条命令的免密规则，写入前先用 `visudo` 检查语法。

```
你的用户名 ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

随时可以在设置菜单里选「移除合盖授权」，或者手动删除这个文件。

万一系统睡眠一直处于禁用状态（面板上会出现「系统睡眠目前处于禁用状态」横幅，点「恢复」即可），也可以在终端里手动恢复：

```sh
sudo pmset -a disablesleep 0
```

## 安装

### 方式一：下载 Release（macOS / Windows）

前往 [Releases](https://github.com/fzj1214/Xingzhe/releases) 下载对应平台压缩包：

- **macOS（Apple Silicon，macOS 14+）**：下载 `Xingzhe-v*-macos-arm64.zip`，解压后将 `醒着.app` 拖入 `/Applications`。
  > 本应用使用本地 ad-hoc 签名，未经过 Apple 公证。首次打开如果提示「已损坏」或「无法验证开发者」，在终端执行一次即可：
  > ```sh
  > xattr -cr /Applications/醒着.app
  > ```
- **Windows 11 x64**：下载 `Xingzhe-v*-windows-x64.zip`，解压后直接运行 `醒着.exe`（已内置 .NET 运行时，无需安装 SDK；如遇 SmartScreen 提示，点「更多信息」→「仍要运行」）。详见 [Windows 版说明](windows/README.md)。

### 方式二：本地源码构建

只需要命令行工具里的 `swiftc`（`xcode-select --install`），不需要 Xcode 工程。

```sh
./build.sh            # 产物 build/醒着.app（arm64，本地 ad-hoc 签名）
./build.sh --install  # 另外装到 /Applications 并打开
./test.sh             # 自检：时间格式、pmset 解析、免密规则与授权脚本、断言、看门进程、计时与低电量保护
./preview.sh          # 把面板的几种状态截图到 build/preview/，检查界面用
```

检查断言是否生效：

```sh
pmset -g assertions | grep Xingzhe     # 应看到 PreventUserIdleSystemSleep named: "Xingzhe: keeping Mac awake"
pmset -g | grep SleepDisabled          # 合盖不休眠开启时为 1
```

## 目录

| 路径 | 内容 |
|---|---|
| `Sources/XingzheApp.swift` | 程序入口、菜单栏图标、退出时的清理 |
| `Sources/AwakeController.swift` | 全部状态与动作：开关、计时、断言、合盖、低电量保护、偏好 |
| `Sources/PanelView.swift` | 弹出面板的界面 |
| `Sources/Theme.swift` | 配色、胶囊开关、按钮样式 |
| `Sources/LidSleep.swift` | `pmset disablesleep`、一次性授权、看门进程 |
| `Sources/PowerAssertion.swift` | IOKit 电源断言 |
| `Sources/PowerSource.swift` | 电池电量与电源状态 |
| `Sources/LoginItem.swift` | 登录时自动打开（SMAppService） |
| `Sources/TimeText.swift` | 倒计时与时刻的文字格式 |
| `scripts/make_icon.swift` | 画 App 图标 |
| `Tests/main.swift` | 自检 |
| `Tests/Preview/main.swift` | 界面预览截图 |

## 许可

本项目采用 [MIT License](LICENSE) 开源。思路参考开源项目 [Macchiato](https://github.com/ObservedObserver/Macchiato)（Apache-2.0）。
