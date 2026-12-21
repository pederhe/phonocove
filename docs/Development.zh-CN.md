# 开发指南

[收听记录与智能推荐里程碑](Listening-Roadmap.zh-CN.md)

[整理中心](Curation.zh-CN.md)使用独立的只读和提案授权。离屏测试用临时曲库验证本机通信权限、字段锁、增量检查、预览、批量应用和跨启动撤销记录，并对 5 万首模拟歌曲计时。性能结果用于同机对比。

[English](Development.md) · [简体中文主页](../README.zh-CN.md) · [翻译指南（英文）](Localization.md)

## 构建环境

使用 macOS 14 或更新版本及支持 arm64、x86_64 两个目标的 macOS SDK。安装 Xcode Command Line Tools 或 Xcode，确保命令行可以找到 Swift、Clang、make、lipo、plutil、codesign 和系统框架。测试与源码导出需要 Python 3.9 或以上版本，无需额外 Python 包。

在项目根目录运行脚本。构建使用 Swift 5 语言模式和 GNU C11，正式版为两个架构分别优化编译，再合并、临时签名并校验。

| 命令 | 结果 |
| --- | --- |
| `./build.sh release` | 生成通用应用 `build/.release.noindex/PhonoCove.app` |
| `./build.sh debug` | 当前架构、关闭 Swift 优化，生成 `build/.debug.noindex/PhonoCove.app` |
| `./build.sh test` | 当前架构、打开优化和测试入口，生成 `build/.test.noindex/PhonoCove.app` |
| `./build.sh install` | 安装或更新 `/Applications/PhonoCove.app` |

可以用 `BUILD_DIR` 覆盖构建目录。显式指定 `release` 可避免安装。在保留了本地 `build/.install-to-applications` 标记且未设置 `BUILD_DIR` 的环境中，无参数运行脚本会进入安装模式。

各构建模式将应用副本和中间文件放在独立的 `.noindex` 隐藏目录中，指定 `BUILD_DIR` 时也沿用此规则。Spotlight 仍可搜索「应用程序」里的正式版。离屏测试退出时会从 Launch Services 注销临时测试应用。

运行 `./build.sh install` 前先退出播放器。安装工具会检查应用标识、可执行文件、版本号、构建号和运行状态。新版副本通过校验后才会替换已安装的应用。发现多个副本时会停止安装。正式版应保持[应用标识](../Resources/Info.plist)不变。曲库默认保存在 `~/Library/Application Support/留声湾/`。

正式版使用本机留声湾数据。调试版、测试版按各自的应用标识使用独立数据目录。只有启用 DEBUG 的程序会读取 `PHONOCOVE_HOME`，用于把测试数据放进临时目录。

### FFmpeg

[构建脚本](../ThirdParty/build-codecs.sh)按需从上游下载 FFmpeg 9.1，解压前验证 SHA-256，再与仓库内的许可文本比对。构建脚本和程序校验通过后，后续构建可复用 `.build/codecs/`。下载的原始包保存在 `.build/downloads/`。

```bash
# 没有网络时使用事先下载的原版源码
FFMPEG_ARCHIVE="$HOME/Downloads/ffmpeg-9.1.tar.xz" ./build.sh release

# 强制重建辅助程序，按需调整每个架构的并发数
JOBS_PER_ARCH=4 ./ThirdParty/build-codecs.sh
```

如果校验失败，请核对版本、下载来源与[公开校验值](../ThirdParty/NOTICE.txt)。升级依赖时一并审查版本、摘要、构建选项和上游许可。

## 目录与数据流

| 位置 | 职责 |
| --- | --- |
| [Sources/App](../Sources/App) | 启动、窗口、媒体键、设置、播放会话协调和资源采样 |
| [Sources/UI](../Sources/UI) | AppKit 视图、可见区域绘制、艺人页、播放栏、音量、设备与菜单 |
| [Sources/Library](../Sources/Library) | SQLite 索引、目录扫描、搜索、专辑与艺人归组、网络挂载、分析、备份和迁移 |
| [Sources/Playback](../Sources/Playback) | 队列顺序、拖动、播放列表和播放计数 |
| [Sources/Audio](../Sources/Audio) | Swift 解码与缓冲、DoP 解析、专业音频、输出诊断、C 音频回调和响度测量 |
| [Resources](../Resources/README.md) | 应用清单、图标、三首合成样曲和原始封面 |
| [Tests](../Tests) | 离线回归、离屏应用测试和单独运行的设备测试 |
| [Scripts](../Scripts) · [Tools](../Tools) | 测试入口、公开文件清单、源码导出、图标打包和本地安装工具 |
| [ThirdParty](../ThirdParty) | FFmpeg 构建脚本、许可和声明 |

### 曲库与播放

- `Library.swift` 处理增量扫描、CUE 分轨和缩略图。`NAS.swift` 按协议、服务器、共享路径和挂载位置检查来源，其他已挂载的网络文件系统由 macOS 负责连接。
- `SearchIndex.swift` 缓存简繁、拼音和首字母。`ArtistIndex.swift` 维护艺人标识与别名，手动专辑例外优先于署名映射和自动匹配。`Albums.swift` 处理多碟和多版本展示。
- `Queue.swift` 用队列位置区分重复条目。`PlayCounts.swift` 根据实际渲染进度累计播放，同一次播放可以跨定位、暂停和重启。
- `Backup.swift` 读取 v1 至 v3 备份，提供校验和回滚。修改持久化结构时请检查旧备份还原与损坏数据处理。

### 音频边界

- `Audio.swift` 在实时回调外处理文件读取、缓冲和设备恢复。`Extra.swift` 调用独立的解码进程。`Audio.c` 使用 AUHAL 输出 PCM，使用独占 AudioDeviceIOProc 和非混音整数格式输出 DoP。实时回调中不要访问网络、文件系统或界面。
- `DoP.swift` 解析双声道未压缩 DSF 和 DSDIFF，处理位序、分块、尾部和定位。C 回调按 [DoP 1.1](https://dsd-guide.com/sites/default/files/white-papers/DoP_openStandard_1v1.pdf#page=2) 添加交替标记，预热和缓冲不足时使用 DSD 空闲码。载波检查只反映主机可用的格式，仍需设备支持。
- `Analysis.swift` 分块计算文件和音频摘要。`Meter.c` 参考 [ITU-R BS.1770-5](https://www.itu.int/dms_pubrec/itu-r/rec/bs/R-REC-BS.1770-5-202311-I%21%21PDF-E.pdf#page=8) 使用双声道 K 加权、400 毫秒区块和门限，按 0.1 LU 分箱，使用四倍插值估算真峰值。结果供版本比较参考。

## 验证

```bash
./Scripts/test.sh
./Tests/Localization/run.sh
python3 Tests/Privacy/test.py
./Tests/Bench/run.sh
```

第一条命令依次运行十组离线测试。安装测试可用 `python3 Tests/Install/test.py` 单独运行，其余各组可运行对应目录下的 `run.sh`。

| 测试 | 覆盖范围 |
| --- | --- |
| Albums · Network | 合成专辑封面、旧索引、模拟挂载、身份冲突、迁移、重连与退避 |
| PlayCounts · Search | 进度、暂停、定位、恢复、无缝切歌、艺人别名和多字段搜索 |
| Recommendations | 模拟慢速 CLI、取消、超时、输出限制、缓存、偏好、电台、MCP 权限组合、AI 工具标记及技能示例参数 |
| DoP · DoPHAL · DoPPlayback | 文件解析、标记、整数载波、连续播放和失败恢复，使用模拟设备 |
| Precision | 合成整数 WAV、FLAC 和 ALAC 的逐样本检查与定位 |
| Install | 在临时目录验证应用升级、重复安装、版本冲突、符号链接和安装失败保护，不写入「应用程序」 |
| Localization | 单独检查各语言的界面、权限文案和格式参数，验证未支持的首选语言回退到英文 |

`PHONOCOVE_STRESS_HOURS=24 ./Tests/DoPHAL/run.sh` 可加速模拟 24 小时的样本流。隐私测试使用临时目录和模拟数据，检查公开清单、暂存内容、路径、敏感文本及素材变更。

`Tests/Bench/run.sh` 需要图形会话并会构建优化测试版。默认不播放音频，覆盖离屏界面、试听曲导入、收藏、智能歌单、分类规则、目录导航、备份恢复和升级。MCP 测试使用临时目录和独立剪贴板，检查固定启动命令、同一客户端重连、临时文件权限、暂停与权限变更。[选曲与电台测试](../Tests/Bench/RecommendationAgentTests.swift)通过本机 MCP 连接与模拟 AI 服务，验证任务轮询、电台创建与更新、失败保留、撤销权限和播放队列。五万首模拟曲库用于测试搜索与滚动、核对分类数量，并分别记录首次分组和返回总览的耗时。截图与测试索引保留在 `.build/tests/`，请勿整批提交。

### 仅限明确选择的设备测试

`Tests/DoPDevice/run.sh` 不带参数时只检查 USB 设备能力和合成静音文件，输出中可能包含设备 UID，请勿原样公开。附加 `--isolated-silence "设备 UID"` 会实际独占设备并输出测试信号。省略 UID 的旧式静音选项仅适用于唯一的 DX5 II。

`Tests/Audio/run.sh` 和 `Tests/Bench/run.sh silent` 也会使用真实的 DX5 II。以上实机测试均不在自动检查中运行。实测前请先断开耳机与扬声器、关闭耳放，确认 DAC 空闲、支持所测格式且没有用作系统默认输出。完成后核对输入格式和原设备状态是否恢复。

## 导出与分发

在干净的公开源码仓库中复核暂存内容，选择一个尚不存在的压缩包名称，再运行以下命令。

```bash
python3 Scripts/public_source.py --tracked --zip dist/source.noindex/phonocove-source.zip
```

解压的源码目录没有 Git 元数据，可省略 `--tracked`。工具只将清单内已检查的文件写入 ZIP，保留脚本执行权限，排除旧提交、扩展属性和本地时间戳。它不会改动仓库历史。更新清单的方法见[贡献指南](../CONTRIBUTING.md)。

对外分发应用前，确认 [Info.plist](../Resources/Info.plist) 与[更新记录](../CHANGELOG.md)一致，在空目录重新构建，校验应用签名和三个可执行文件的两种架构。运行构建脚本得到的是本地临时签名版本。请明确标明实际签名和公证状态。

分发含 ffmpeg 与 ffprobe 的应用时，请在同一下载位置提供对应的留声湾源码、构建脚本和本次构建所用的原版 FFmpeg 源码包，保留许可和声明。详见[第三方声明](../ThirdParty/NOTICE.txt)及 [FFmpeg 的许可指南](https://ffmpeg.org/legal.html)。

## 自动发布

在准备发布的提交上创建并推送一个新的正式版本标签，格式为 `v主版本.次版本.修订号`。例如，在已通过测试的主分支上执行以下命令将直接发布 2.3.0。

```bash
git tag v2.3.0
git push origin refs/tags/v2.3.0
```

[macOS 工作流](../.github/workflows/ci.yml)会运行检查，重新构建通用应用，解压验证签名和架构，再创建 GitHub Release。普通分支提交、PR、手动运行和预发布标签均不会发布。标签决定应用显示的版本号，内部构建号沿用 Info.plist。用对应版本执行 `PHONOCOVE_RELEASE_VERSION=2.3.0 ./build.sh release` 可复现该版本的构建。

可在[更新记录](../CHANGELOG.md)中添加以 `## 2.3.0` 或 `## 2.3.0 — 标题` 开头的双语说明。没有对应章节时，发布页只使用通用安装与校验说明。将应用、留声湾源码、FFmpeg 源码和 `SHA256SUMS.txt` 四个附件下载到同一目录，运行 `shasum -a 256 -c SHA256SUMS.txt` 即可校验。

在干净的仓库中运行 `python3 Scripts/release.py` 可在本地试打包。压缩包默认输出至 `dist/release.noindex/`，GitHub Actions 沿用 `dist/release/`。解压校验在临时 `.noindex` 目录内完成。自定义输出时可指定以 `.noindex` 结尾的新目录，例如 `--output dist/check-2.3.0.noindex`，避免压缩包进入 Spotlight。脚本不会上传文件。

若遇临时故障，请先检查是否有未完成的草稿，再重跑原任务。重跑不会覆盖已发布的版本。

首次运行使用 Intel Mac，重跑时使用 Apple 芯片 Mac，以便在一种运行环境紧张时换用另一种。两种环境都会构建并验证 arm64 和 x86_64 两个架构。
