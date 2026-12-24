# 留声湾 · PhonoCove

[English](README.md) · **简体中文**

**下一张让你反复听的专辑，可能早就在你的硬盘里了。**

留声湾是一款开源的 macOS 原生音乐播放器。把 Mac、移动硬盘或 NAS 里的音乐加进来，让 **AI 从你的收藏里挑唱片**，告诉你为什么值得听。点一下封面，就从第一首开始。

已经在用 Codex 或 Claude Code？通过 **MCP** 接上曲库，试试这句话。

> 找出我打过五星的歌。从这些歌所在的专辑里，各挑一首我还没听过的，存成歌单《五星之外》。

关掉聊天窗口，打开留声湾，歌单就在那儿。

**[下载 Mac 版](https://github.com/pederhe/phonocove/releases/latest)** · [第一次听](docs/Getting-Started.zh-CN.md#第一次听) · [接入 MCP](docs/Getting-Started.zh-CN.md#设置本机-mcp) · [更新记录](CHANGELOG.md)

macOS 14 及以上 · Apple 芯片与 Intel · [免费开源（MIT）](LICENSE) · 播放无需注册

![留声湾「为你推荐」中的唱片封面、推荐理由和私人电台](docs/images/for-you.png)

*「为你推荐」界面示例，使用内置试听曲。*

## AI 推荐 · 用一句话开个私人电台

> 我喜欢 Bill Evans，但今晚想换个钢琴手。还是钢琴三重奏，要有那种坐在小酒馆最后一排的感觉。

在「为你推荐 → 新建电台」里写下这句话。留声湾会从你的曲库里选出一批专辑，给每张配上推荐理由。喜欢这期选曲，下次点开电台就能重听。想换一批，点「AI 更新电台」。

**说不清今晚想听什么？** 点骰子「随机灵感」，看哪一句正好说中了你。可以反复换、随手改，掷骰子不消耗 AI 额度。

也可以直接点「AI 选曲」。AI 会参考曲库样本、收藏、评分和收听摘要，在后台挑唱片。当前这首照常播放。换一张、重听上次推荐，或者回到原来的队列，都不用再请求 AI。

在「推荐设置」里选择已登录的 Codex、Antigravity（agy）或 Claude Code 官方命令行工具，就能开始。使用 Codex 或 agy 还可以开启每日自动更新，让推荐和电台灵感一起换新。[设置 AI 推荐与私人电台](docs/Getting-Started.zh-CN.md#收听记录与为你推荐)

## 开放 MCP · 让你常用的 AI 翻翻唱片架

留声湾内置 MCP 服务。连接你信任的 AI 客户端后，它能按授权查询曲库、查看播放统计，还能把对话里想到的点子做成留声湾里的歌单、动态分类和私人电台。

### 给没听完的唱片留个位置

> 建一个叫「待续」的分类，把我听了几首、却没听完整张的爵士专辑放进去。先让我看看有哪些。

确认范围后，让 AI 保存为动态分类。下次点开「待续」，听完的唱片会自动从列表里消失，刚听了几首的又会进来。

### 在聊天窗口里开个电台

> 用留声湾给我建个周五下班电台。从我熟悉的歌开始，后半程多挑些平时很少听的艺人。

选曲完成后，打开「为你推荐」就能看到新电台。你也可以在聊天里问「上次给我推荐了哪几张，为什么？」查询已有结果时，留声湾直接读取本机缓存。

### 把一团乱的专辑名理清楚

> 把专辑名里夹着的 FLAC、24bit 和采样率找出来。保留年份和重制版信息，先给我看修改前后的对照。

在「整理中心」逐条预览，确认后才应用资料修改。改动保存在留声湾，原始音乐文件保持原样。[了解整理中心](docs/Curation.zh-CN.md)

打开「设置 → 数据与隐私」，启用 MCP，按需勾选权限，点「复制 MCP 配置」并粘贴到客户端。只想查歌可先开「读取曲库」。保存歌单、动态分类或创建电台需要「本地 Agent」。整理提案另有独立权限。

[配置 MCP](docs/Getting-Started.zh-CN.md#设置本机-mcp) · [安装 PhonoCove 技能](skills/phonocove) · [查看工具与调用示例](skills/phonocove/references/tools.md)

## 不接 AI，今晚也能听点新鲜的

按 **⌘O** 选个音乐文件夹，打开「随便听听 → 未拆封」。留声湾会从没有播放记录的专辑里抽一张，按原曲序从头放。想回到刚才那首，点「恢复原队列」。

同一张专辑收了好几个版本？打开「分析与版本对比」，看看响度和动态余量，再选两个版本开始等响试听，按 **⌘B** 来回切换。版本建议来自本机音频测量，哪一版设为首选由你定。

- **看着音乐动起来。** 按 ⌘P 进入「正在播放」，从封面切到双声道 VU 表。选暖琥珀或深海蓝，调表针灵敏度不会改变播放音量。
- **看清音乐怎么送到 DAC。** 支持独占输出、采样率跟随、整数 PCM 和 DSD 直通（DoP）。在信号路径里查看实际输出格式和 Mac 端样本校验结果。
- **把散落各处的收藏放在一起。** 浏览本地、外接硬盘和 SMB 共享，归组多碟与不同发行版本。支持简繁、拼音和首字母搜索，保留离线索引。
- **整张听，也能分轨听。** 支持 FLAC、ALAC、WAV、AIFF、MP3、AAC、APE、DSF、DFF 和 CUE 分轨，以及 ReplayGain、智能歌单、M3U / M3U8、曲库备份与迁移。

**DoP 会绕过留声湾的音量和静音。** 启用前请摘下耳机，调低硬件音量，并确认设备支持 DoP。[设备设置与限制](docs/Getting-Started.zh-CN.md#用-usb-小尾巴或台式-dac-直通播放-dsd)

## 曲库和权限，由你掌握

AI 和 MCP 默认关闭。内置 AI 选曲会把曲库样本、偏好等资料交给所选服务，可能消耗额度。选曲请求不包含音频文件或文件路径。

同一 Mac 账户下能运行连接命令的应用共用 MCP 权限。「本地 Agent」能读取文件路径和播放统计，直接保存歌单、分类和分析结果。外部客户端可能向服务商发送数据，请只授权你信任的工具。[隐私说明](PRIVACY.md#隐私说明)

## 下载与安装

1. **[下载最新版留声湾](https://github.com/pederhe/phonocove/releases/latest)**，选择以 `-macOS-universal.zip` 结尾的文件，Apple 芯片和 Intel Mac 使用同一个包。
2. 解压，把 `PhonoCove.app` 拖进「应用程序」。升级时先退出播放器，再选择「替换」。应用使用本地临时签名，未经 Apple 公证，首次打开可能出现系统验证提示。
3. 想先试试？点「添加三首试听曲」，用 44.1、48 和 96 kHz 的 FLAC 样曲体验播放。也可以按 **⌘O** 加入自己的音乐，去「为你推荐」挑第一张。

每个版本都附带 SHA-256 校验文件、留声湾源码和对应的 FFmpeg 源码。也可以[从源码运行](#从源码运行)。

[使用指南](docs/Getting-Started.zh-CN.md) · [开发指南](docs/Development.zh-CN.md) · [性能实测](docs/Listening-Roadmap.zh-CN.md) · [贡献指南](CONTRIBUTING.md)

## 界面语言

支持简体中文和英文。默认跟随系统，未支持的语言回退到英文。在「设置 → 通用 → 语言」切换后重新打开应用，曲库、原始标签和播放记录保持不变。

## 从源码运行

在 Mac 上安装带 macOS SDK 的 Xcode Command Line Tools 或 Xcode。克隆仓库或解压源码，在项目根目录执行以下命令。

```bash
./build.sh release
open build/.release.noindex/PhonoCove.app
```

首次构建会从 [FFmpeg 官网](https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz) 下载 9.1 源码，核对 SHA-256 后编译。已有同一份源码包时可以离线构建。

```bash
FFMPEG_ARCHIVE="$HOME/Downloads/ffmpeg-9.1.tar.xz" ./build.sh release
```

本地构建目录已排除在 Spotlight 搜索之外。要在 Spotlight 中找到留声湾，请先退出应用，再运行 `./build.sh install` 安装到「应用程序」。构建目录和「应用程序」中的正式版共用 `~/Library/Application Support/留声湾/` 下的曲库。只想试改代码时，可用 `./build.sh debug` 生成数据独立的调试版。

## 开发与测试

源代码按应用、音频、曲库、播放队列和界面划分，见 [Sources](Sources)。[开发指南](docs/Development.zh-CN.md) 包含目录说明、构建选项、离屏测试和分发检查。

```bash
./Scripts/test.sh
./Tests/Localization/run.sh
python3 Tests/Privacy/test.py
python3 Scripts/public_source.py
```

以上命令使用离线数据，不连接真实共享或播放音频。欢迎按[贡献指南](CONTRIBUTING.md)提交问题与改动。漏洞请按[安全报告说明](SECURITY.md)私下反馈。

## 许可

留声湾的原创代码与文档采用 [MIT 许可证](LICENSE)。应用另行调用独立的 ffmpeg 和 ffprobe 程序，它们按 LGPL 2.1 或后续版本分发。构建参数、源码校验值和分发说明见[第三方声明](ThirdParty/NOTICE.txt)与[构建脚本](ThirdParty/build-codecs.sh)。
