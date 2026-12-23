# Changelog · 更新记录

## 3.4.0 — Stereo VU Meters

- Open **Now Playing** (⌘P) and switch from **Cover** to **VU** without interrupting playback. The two needles show left and right channel levels before gain adjustments. During DoP playback, PhonoCove estimates levels separately from the DSD data.
- Choose amber or blue and adjust meter sensitivity to see quieter passages more clearly. The slider leaves playback volume unchanged. PhonoCove remembers the view, color and sensitivity.
- Manually pausing floating-point PCM now adds a short fade of about 10 ms and lets the device finish playing buffered audio to reduce clicks. Gapless transitions, integer PCM and DoP remain free of fades.

### 简体中文

- 打开「正在播放」（⌘P），在顶部从「封面」切换到「VU」，音乐会继续播放。左右表针分别显示增益调整前的声道电平。使用 DoP 直出时，播放器从 DSD 数据中单独估算电平。
- 可选暖琥珀或深海蓝。听到较轻的段落时，向右拖动灵敏度滑块就能看清表针变化，播放音量保持不变。留声湾会记住上次的视图、配色和灵敏度。
- 手动暂停浮点 PCM 播放时，留声湾会用约 10 毫秒淡出，再让设备播完缓冲中的尾音，减少暂停时的爆音。无缝衔接、整数 PCM 和 DoP 直通仍不加淡入淡出。

## 3.3.0 — Native Playback and Personal Station Ideas

- PhonoCove automatically tries native integer PCM on compatible devices in exclusive mode with sample rate matching and unity gain. Check the signal path to see why playback fell back to floating point. Adjacent CUE tracks stay continuous during resampling.
- Verify PCM and DoP samples on your Mac and see how many frames matched. Verification ends at the Mac output callback and does not cover the DAC.
- Compare editions of an album locally. When measurements support a recommendation, PhonoCove suggests which edition to audition first. You choose whether to change your preferred edition.
- Click **Random Idea** in **New station** to fill in a listening preference. Roll again or edit the text before creating the station. The dice work locally, even before the first AI update.
- **Get AI Picks** and optional daily updates save up to six ideas based on your library and listening preferences. Generating ideas uses the same request as your picks.
- **Get AI Picks**, **Create Station** and **Refresh with AI** now send requests directly to the selected service in the background. Keep listening while picks update. Cancelling or a failed request leaves your previous selection available.
- Filter album categories by listening progress and combine groups of rules. With **Local Agent** permission, trusted MCP clients can also manage categories and request AI picks or personal stations through your selected service.
- PhonoCove opens to **For You** and restores your queue and position without starting playback. Shuffle now carries over between albums in a station.
- Larger messages above the playback bar let you play new picks or undo a metadata edit. Hover to keep a message visible. Errors stay in the upper right with a retry button for AI requests.
- Mixed playlists remember DoP confirmation for the current device. Switching back from PCM prompts again at 10% effective software gain (−20 dB) or below.

### 简体中文

- 在独占输出、跟随采样率且软件增益为 0 dB 时，留声湾会自动尝试以原采样率直出整数 PCM。音源或设备不兼容时会改用浮点 PCM，可在信号路径查看原因。重采样时，相邻的 CUE 分轨也能连续播放。
- 可查看 PCM 和 DoP 的样本校验结果及已核对的帧数。校验到 Mac 输出回调为止，不含 DAC 内部。
- 在「分析与版本对比」中，播放器根据本机测量结果建议先试听哪个版本。只有你点击「设为首选」才会更改首选版本。
- 「新建电台」新增「随机灵感」。点骰子填入一条偏好，可以再换一条或编辑后创建。首次 AI 更新前也能使用本地灵感。
- 「AI 选曲」和可选的自动更新会根据曲库和收听偏好生成最多 6 条灵感，保存在本机。生成灵感与选曲共用一次请求。
- 点「AI 选曲」「创建电台」或「AI 更新电台」后，留声湾会在后台直接请求所选服务。结果就绪后自动刷新，不打断播放。取消或失败时仍可收听原来的推荐。
- 自定义分类支持按专辑收听进度筛选和组合条件组。授权「本地 Agent」后，受信任的 MCP 客户端还可管理分类、通过你选择的服务选曲或创建电台。
- 每次启动留声湾时默认显示「为你推荐」，恢复队列和播放进度，等待你手动播放。电台切换到下一张专辑时会保留随机播放设置。
- 播放栏上方的提示已加大，可直接播放新推荐或撤销资料编辑。鼠标悬停时暂停倒计时。错误提示在右上角保留，AI 选曲失败时可点「重试」。
- 混合播放列表会记住当前设备的直通确认。从 PCM 切回 DSD 直通时，软件增益（含响度调整）降至 10%（−20 dB）或以下才会再次提醒。

## 3.2.0 — For You and Personal Stations

- Open **For You** in the sidebar to browse picks and see why each track was chosen. Play the whole selection or start with one cover, then return to your previous queue.
- Ask Codex, Antigravity (agy) or Claude Code to pick music from your library. Preview the request before sending it. Save a prompt as a personal station and replay cached picks without another AI call.
- Press **⌘,** to manage sound, library sources, recommendations and privacy in one Settings window.
- In **Settings → Data & Privacy**, choose whether MCP clients on your Mac can search the library, read metadata or suggest edits. Review suggestions in Curation Center before applying them. The original audio files stay unchanged.

AI and MCP are off by default. AI requests may send metadata to your provider and use your plan allowance. MCP permissions persist across launches and apply to apps running under your macOS account. Review them before enabling sharing.

### 简体中文

- 从侧栏打开「为你推荐」，查看推荐理由。点封面从这一首开始听，也可以播放全部，听完随时回到原队列。
- 用 Codex、Antigravity（agy）或 Claude Code 从曲库选歌。发送前可预览请求，把一句话保存成私人电台。重听缓存推荐无需再次调用 AI。
- 按 **⌘,** 打开独立设置窗口，集中管理音频输出、曲库来源、推荐和隐私。
- 在「设置 → 数据与隐私」分别授权 MCP 客户端搜索曲库、读取资料或提交修改建议。建议由你在整理中心审核，原始音频文件保持不变。

AI 和 MCP 默认关闭。AI 请求可能向服务商发送元数据并消耗额度。MCP 权限重启后仍然有效，适用于当前 macOS 账户下运行的应用，请在启用前核对。

## 3.1.0 — AI Recommendations and Open MCP

- **AI recommendations**. Pick albums and tracks with Codex, Antigravity (agy) or Claude Code. Generate a batch in the background and switch between cached picks without another AI call. Save personal stations and optionally record listening history.
- **Open MCP tools**. Give a trusted client temporary read access or let it propose metadata corrections, artist merges, edition groups and multi-disc sets for review.
- **Curation Center**. Check new or changed editions, preview local title cleanup, protect fields and undo the last batch. Only your approval applies corrections in PhonoCove. Original files stay intact.
- Select and copy album titles and details from the album page.

AI and MCP are off by default. External clients may transmit metadata and use your plan allowance. See [For You](https://github.com/pederhe/phonocove/blob/main/docs/Getting-Started.md#listening-journal-and-for-you), [Curation Center](https://github.com/pederhe/phonocove/blob/main/docs/Curation.md) and [privacy](https://github.com/pederhe/phonocove/blob/main/PRIVACY.md).

### 简体中文

- **AI 推荐**。使用已登录的 Codex、Antigravity（agy）或 Claude Code 在后台选曲，切换缓存推荐无需再次调用 AI。支持私人电台和可选的收听记录。
- **开放 MCP 接口**。临时授权你信任的客户端只读查询曲库，或允许它提交资料修正、艺人合并、版本归组和多碟整理建议。
- **整理中心**。按版本检查新增或变动的专辑资料，预览标题清理，锁定字段或整批撤销。修改由你确认后在留声湾中生效，原始文件保持不变。
- 支持在专辑详情页选中并复制标题和专辑信息。

AI 和 MCP 默认关闭。外部工具可能将资料发送给服务商并消耗额度。详见[为你推荐](https://github.com/pederhe/phonocove/blob/main/docs/Getting-Started.zh-CN.md#收听记录与为你推荐)、[整理中心](https://github.com/pederhe/phonocove/blob/main/docs/Curation.zh-CN.md)和[隐私说明](https://github.com/pederhe/phonocove/blob/main/PRIVACY.md#隐私说明)。

## 2.4.0 — Surprise Me

- Start an album or a song from your library, category or folder. Rediscover older plays and try unplayed albums. Skip offline sources and return to your previous queue and position.

### 简体中文

- 新增「随便听听」，支持随机专辑、遗忘的唱片、未拆封和单曲漫游。可以从全库、分类或文件夹中抽取，跳过离线来源，并随时恢复原队列与进度。

## 2.3.0 — Library Categories and Folder Browsing

- Browse cover grids by folder, genre, decade, region, language, composer or tags. Pin folders and save categories that combine paths and metadata across sources. Search, filter and play music within each category.
- The app uses the same filename in every language. Finder shows the localized name. `./build.sh install` updates the app in place and keeps your library and settings.

### 简体中文

- 新增「分类」，按文件夹、流派、发行年代、地区、语言、作曲或个人标签浏览封面。在文件夹中可切换专辑、艺人、歌曲和子目录。支持固定目录、跨来源自定义分类，以及分类内搜索、筛选和连续播放。
- 不同语言使用统一的应用文件名，访达按语言显示应用名称。`./build.sh install` 支持原位升级，保留曲库和设置。

## 2.2.1 — Bit-Perfect Status and Live Output Formats

- The Bit-Perfect row in Audio Output now distinguishes “Verified on this Mac”, “Original sample rate” and “Audio processed”. It explains when resampling, gain adjustments or DSD conversion affect playback. Verification covers the signal path on your Mac.
- Open **Playback → Playback Diagnostics** to compare the Core Audio virtual format with the device’s physical format. Both show sample rate, bit depth, sample type and channel count when available.
- Improved offline playback tests for network interruptions and delayed callbacks. Failures now include the test case, source line and simulated device state.

### 简体中文

- 「音频输出」的 Bit-Perfect 一栏现在区分「主机端已校验」「原始采样率输出」和「音频已处理」，并说明重采样、增益调整或 DSD 转 PCM 等处理原因。校验范围仅限 Mac 端的信号路径。
- 打开「播放 → 实时播放诊断」，可对照 Core Audio 的虚拟格式与设备的物理格式，查看采样率、位深、整数或浮点类型及声道数。驱动未提供的格式会标为「未获取」。
- 改进断网重试和异步回调的离线播放测试。测试失败时会记录用例、源码行号和模拟设备状态。

## 2.2.0 — English Language Support

- Choose English or Simplified Chinese in the app menu. Unsupported languages default to English.
- Added an English home page, quick start, developer guide and translation guide. The Chinese README and user guide are still available.
- Adjusted the playback bar, signal path, sorting controls and editors to accommodate longer labels.
- New libraries start on the system audio output. Existing device preferences are preserved. Debug and test builds have separate data directories.
- Added verified FFmpeg builds, off-screen tests, offline checks, a source manifest and contribution templates.

### 简体中文

- 新增英文界面，支持跟随系统或在应用菜单中选择简体中文和英文。未支持的语言使用英文。
- 英文 README 作为项目首页，保留中文版和中文使用指南，新增英文快速入门。
- 调整播放栏、信号路径、排序、资料编辑和智能歌单窗口，适应不同长度的文案。
- 首次启动使用系统默认输出，保留已有配置中的设备选择。调试版与测试版默认使用各自的数据目录。
- 分离播放器、离屏测试和构建产物。构建时从校验过的 FFmpeg 源码生成两个辅助程序。
- 增加离线测试入口、公开文件清单、源码导出检查及 GitHub 协作模板。

## 2.1.2

- DSD 直通支持按所选 USB 设备的输出能力检查 DoP，移除 DX5 II 型号限制。
- 在歌曲菜单中预检 DSD64、DSD128 和 DSD256 的载波要求。开启直通后遇到不支持的格式会停止并提示。
- 补充模拟 USB 设备的播放与拒绝路径测试。

## 2.1.1

- 点击喇叭弹出竖向音量条，支持滚轮微调和静音恢复。
- NAS 和设置菜单会根据屏幕可用空间选择展开方向。

## 2.1

增加评分、专辑收藏、图册、指纹关联、音频分析、等响对比和进阶智能歌单。

## 2.0

增加整数 PCM 原精度输出、内存预读、ReplayGain 和实时诊断。

## 1.9

增加多选拖动、待播顺序、随机循环及 M3U 和 M3U8 播放列表。

## 1.8

增加曲库健康检查、批量修正、曲号和年份整理及独立歌曲身份记录。
