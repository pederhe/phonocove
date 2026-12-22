# 留声湾 · phonocove

[English](README.md) · **简体中文**

**给你的音乐，一个安静的港湾。**

留声湾是一款轻量的 macOS 原生音乐播放器，统一管理本机、外接硬盘和 NAS 中的音乐。打开就能听，也可以用已有的 AI 工具挑选下一张专辑，通过开放的 MCP 接口查询和整理曲库。

- **AI 推荐** — 用已登录的 Codex、Antigravity（agy）或 Claude Code 根据你的收藏和收听偏好选曲。后台生成一批推荐，换一张直接读本地缓存，无需再次调用 AI。
- **开放 MCP 接口** — 通过模型上下文协议（MCP）授权你信任的 AI 客户端查询专辑、版本和已有音频测量。单独开启整理提案后，AI 可以提交修改建议，由你预览和确认。
- **轻量高效** — 采用 Swift、AppKit 和 Core Audio 原生开发，兼顾老款 Intel Mac。
- **专业音频** — 支持独占输出、采样率自动跟随、整数 PCM 原精度输出和 DSD 直通（DoP）。
- **本地优先** — 播放无需账号。AI 和 MCP 默认关闭，资料修正保存在留声湾中，原始音乐文件保持不变。

**macOS 14 及以上** · **Apple 芯片与 Intel** · [免费开源（MIT）](LICENSE)

![留声湾「为你推荐」首页，展示 AI 选曲、推荐理由和私人电台](docs/images/for-you.png)

*「为你推荐」使用内置试听曲展示 AI 推荐示例。*

[使用指南](docs/Getting-Started.zh-CN.md) · [更新记录](CHANGELOG.md) · [开发指南](docs/Development.zh-CN.md) · [隐私说明](PRIVACY.md) · [贡献指南](CONTRIBUTING.md)

## 让 AI 认识你的曲库

> 今晚想听钢琴三重奏。从最近没听过的唱片里挑几张，优先选我喜欢的艺人。

点边栏「为你推荐」，可直接播放本地精选。在「推荐设置」选择已登录的官方 CLI 后，点「AI 选曲」就能在后台生成推荐。你可以继续听歌，结果就绪后页面会自动更新。也可以用一句话创建私人电台。切换 AI 工具时，本机偏好和电台仍然保留。[推荐与电台使用指南](docs/Getting-Started.zh-CN.md#收听记录与为你推荐)

> 找出专辑名中夹有音质标记的唱片，保留版本信息，把修改前后的差异列给我看。

在「设置 → 数据与隐私」启用 MCP，按需勾选读取曲库、读取曲目资料和整理规则、提交整理建议。当前 Mac 账户下的应用共用一套权限。在「设置 → 曲库与 NAS」打开整理中心审核建议，整理提案须经审核，保留原始音乐文件。[整理中心与 MCP 工具](docs/Curation.zh-CN.md)

> 复盘上期探索歌单，找出反复听的专辑，再挑一些不同流派的作品。

将 [phonocove 技能目录](skills/phonocove) 复制到客户端的技能目录，配置 MCP，按需勾选「本地 Agent」。它允许客户端读取音频路径和播放统计，直接保存音乐特征、动态分类和歌单。你也可以说「用留声湾 AI 重新选一批专辑」或「创建一个适合雨天的钢琴三重奏电台」。生成请求会调用留声湾已选的 AI 服务，可能消耗额度。查看已有结果不调用 AI。[开发目标与验收](docs/Discovery-Goals.zh-CN.md)

[已发布的 macOS 版本](https://github.com/pederhe/phonocove/releases/latest) · [更新记录](CHANGELOG.md) · [性能实测](docs/Listening-Roadmap.zh-CN.md)

第三方 AI 工具可能把已授权的资料发送给服务商并消耗额度。详见[隐私说明](PRIVACY.md#隐私说明)。

## 界面语言

留声湾支持简体中文和英文。首次启动跟随系统的首选语言，未支持的语言默认显示英文。在「设置 → 通用 → 语言」选择「跟随系统」、English 或简体中文，重新打开应用即可切换。切换语言不会改动曲库、原始标签或播放记录。

## 可以做什么

| 场景 | 功能 |
| --- | --- |
| 浏览收藏 | 按专辑、艺人、[分类和文件夹](docs/Getting-Started.zh-CN.md#分类与文件夹)浏览，归组多碟专辑和多个发行版本，按简繁、全拼或首字母搜索 |
| [随便听听](docs/Getting-Started.zh-CN.md#随便听听) | 从全库、分类或文件夹抽取随机专辑、遗忘的唱片、未拆封专辑或单曲，随时恢复原队列 |
| 整理曲库 | 评分、收藏、封面和图册、本地资料修正、智能歌单、M3U 与 M3U8、备份与迁移 |
| 添加音乐 | 读取本地和已挂载目录，通过 SMB 连接 NAS，保留离线索引，可选空闲重连 |
| 播放与比较 | FLAC、ALAC、WAV、AIFF、MP3、AAC、APE、DSF、DFF 和 CUE 分轨，支持 ReplayGain、响度分析与等响对比 |
| 选择输出 | 独占与采样率跟随、自动整数 PCM 输出、DoP 和主机端样本校验 |
| 查看信号路径 | 从源文件到输出设备，查看音源规格、处理方式和实际传输格式 |

首次启动使用系统默认输出。点「添加三首试听曲」即可体验 44.1、48 和 96 kHz 的合成 FLAC 样曲。按 ⌘O 选择自己的音乐目录。

**DoP 会绕过留声湾音量和静音。** 开启前先摘下耳机，调低小尾巴或耳放音量，并确认 USB 设备支持 DoP。PCM 播放保留你的音量设置。详见[使用指南中的设备设置与限制](docs/Getting-Started.zh-CN.md)。

## 下载与安装

打开 [Releases](https://github.com/pederhe/phonocove/releases)，下载文件名以 `-macOS-universal.zip` 结尾的通用包。解压后把应用拖入「应用程序」。Apple 芯片与 Intel Mac 使用同一份安装包。每个版本都附有 SHA-256 校验文件、留声湾源码和对应的 FFmpeg 源码。

3.3.0 版在条件满足时自动使用整数 PCM 直出，新增主机端样本校验、本地专辑版本推荐和私人电台「随机灵感」。也可以[从 `main` 分支源码运行](#从源码运行)。

应用使用本地临时签名，未经 Apple 公证，首次打开时 macOS 可能显示验证提示。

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
