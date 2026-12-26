# 录音来源

- planish 的 [Turning a page](https://commons.wikimedia.org/wiki/File:Turning_a_page.ogg)，作者将录音发布到公共领域。
- cori 的 [Old book](https://commons.wikimedia.org/wiki/File:Old_book.ogg)，作者将录音发布到公共领域。

`record_*.wav` 从上述录音裁切，经过低频滤除、限幅、首尾淡化，再做 loudnorm（约 -16 LUFS、真峰值 -1.2 dBTP），让翻页 / 掀起 / 落定 / 合书在手机正常音量下也听得清。裁切与响度参数见 `tools/prepare_recordings.ps1`。

书架音效（`tools/prepare_recordings.ps1` 生成）：

- `ui/shelf_pull_1.wav`（取书 / 抽出）：MasterSuite 的 [book pullout](https://freesound.org/people/MasterSuite/sounds/667384/)（Freesound 667384）0–0.37s 全段；CC0 公共领域。
- `ui/shelf_pull_2.wav`（取书 / 抽出，第二个变体）：Caitlin_100 的 [Pulling books from a bookcase.mp3](https://freesound.org/people/Caitlin_100/sounds/365527/)（Freesound 365527）0.22–0.86s；CC0 公共领域。
- `ui/shelf_open_1.wav`（翻开封面）：Joao_Janz 的 [Lrg_Hard_Open_01.wav](https://freesound.org/people/Joao_Janz/sounds/552961/)（Freesound 552961，Book Foley Pack #1）0.20–0.95s；CC0 公共领域。
- `ui/shelf_open_2.wav`（翻开封面，第二个变体）：Joao_Janz 的 [Large_XtraThick_Hard_Open_07.wav](https://freesound.org/people/Joao_Janz/sounds/552980/)（Freesound 552980，Book Foley Pack #1）1.42–2.32s；CC0 公共领域。
- `ui/shelf_shelve_1..2.wav`（放回 / 归架）：从原有 `ui/book_close_*` 落定 thud 采样再加工（loudnorm + 电平微调 + 限幅）。

0.2.4 曾从 `record_lift_*` 派生取书声（随机二选一，听感像翻页），0.2.5 改成 lavfi 合成，
仍被嫌不好听；0.2.6 起改用上面的真实录音（只裁切 + 首尾淡入淡出 + 电平归一 + 限幅）。
源 mp3 缓存在 `.tmp/audio-source/`（不进包），可从上述链接重新下载。以上均为
16bit / 44.1kHz / 单声道。

## 环境音：内置场景（1.0 新增）

`classic`「纸间风声」仍沿用原有的 `ambience/room_loop.wav`、`wind_loop.wav`、
`bird_1..3.wav` 五条短素材（本轮未改动、未新增来源），由 `AmbienceMixer` 三层实时混音。

新增 4 个约 5 分钟的可循环场景 **全部由项目内脚本程序化合成**，没有使用任何第三方
录音、采样或商业素材；没有额外的署名 / 许可义务。`room_loop` 等旧占位素材的来源
仍待后续补齐（若公开分发，建议一并替换成下面的程序化场景）。

| 文件 | 场景 | 时长 | 格式 | 码率 | 体积 |
| --- | --- | --- | --- | --- | --- |
| `ambience/scene_rain.mp3` | 雨夜书房 | 300.00s | MP3 单声道 44.1kHz | 64kbps CBR | 2,400,683 B（2.29MB） |
| `ambience/scene_hearth.mp3` | 炉火夜读 | 300.00s | MP3 单声道 44.1kHz | 64kbps CBR | 2,400,683 B（2.29MB） |
| `ambience/scene_morning.mp3` | 晨光窗边 | 300.00s | MP3 单声道 44.1kHz | 64kbps CBR | 2,400,683 B（2.29MB） |
| `ambience/scene_library.mp3` | 旧图书馆 | 300.00s | MP3 单声道 44.1kHz | 64kbps CBR | 2,400,683 B（2.29MB） |

- 4 个场景合计 **9,602,732 B = 9.16MB**；连同原有翻页 / 书架 / classic 素材，
  `assets/audio/` 合计 **12,084,554 B = 11.52MB**，控制在 14MB 以内。
- 编码：`libmp3lame`，CBR 64kbps，单声道 44.1kHz，ID3v2.3 带标题；Android / iOS / Web
  的 `audioplayers` 都能直接 `AssetSource` 循环播放。`pubspec.yaml` 已声明
  `assets/audio/ambience/` 整目录，新增文件自动入包。
- 生成脚本：`tools/generate_ambience_scenes.py`（只依赖 Python 3.10+ / numpy /
  ffmpeg + ffprobe；固定随机种子 1101/2202/3303/4404）。重生成：

  ```powershell
  # 在 project/ 目录下；ffmpeg 可从 FFMPEG 环境变量、PATH 或本机已知路径找到
  python tools/generate_ambience_scenes.py                # 4 个全部重生成（数分钟）
  python tools/generate_ambience_scenes.py --only rain    # 只重生成某一个
  python tools/generate_ambience_scenes.py --verify       # 只校验现有产物，不解码/重合成
  python tools/generate_ambience_scenes.py --report out.json  # 额外输出机器可读报告
  ```

  脚本会打印每层相对电平、母带前后的接缝指标与最终时长 / 码率 / 体积；校验失败
  会以非 0 退出。中间母带 WAV 与解码校验文件只放系统临时目录，不落进仓库。

### 合成与「无缝循环」处理

没有外部素材，全部由 numpy 合成：

- **噪声底**：白噪声经 FFT 按目标频谱整形（雨幕嘶声、雨体、远雨、炉膛低鸣、火焰、
  晨风、旧屋 room tone 等），频谱直接决定质感。
- **慢包络**：周期性的低频 FFT 噪声（0.06–3.5Hz）做呼吸、火苗跳动与风势；
  `sin` 周期弧线负责 5 分钟里的「雨势渐强 → 渐弱」「炉火由旺转弱」。
- **事件**：阻尼正弦（雨滴、风铃、钟摆）、短噪声脉冲（雨点、柴火噼啪/爆响）、
  FM 扫频合成（鸟鸣的 tweet / warble / trill / peep / coo）、噪声 × 包络（翻纸、
  木地板吱呀、远雷）、脉冲串环形卷积（细密雨点）。
- **无缝**：上面所有噪声按 300s 整段频域生成、慢包络只含整数周期、事件按
  `index mod N` 环形落点（跨接缝的尾巴自动绕回开头）；最后再显式做 3s
  首尾交叉淡化（对周期信号等价于恒等，`seam_power_crossfade()` 里保留公式与说明）。
- **接缝校验**：解码最终 MP3 后比较「最后 1 个样本 → 第 1 个样本」的跳变与音频内部
  相邻样本差的 99.9 分位（接缝不得比正常波形变化更突兀），并比较首尾各 0.5s 的
  RMS 差。结果（解码后）：

  | 场景 | 接缝跳变 | 内部 99.9 分位 | 首尾 0.5s RMS 差 |
  | --- | --- | --- | --- |
  | 雨夜书房 | 0.01743 | 0.08546 | -0.11 dB |
  | 炉火夜读 | 0.00647 | 0.03057 | +0.49 dB |
  | 晨光窗边 | 0.00540 | 0.06100 | -0.75 dB |
  | 旧图书馆 | 0.00382 | 0.02938 | +0.03 dB |

  （MP3 的编码器延迟 / padding 由解码器按 LAME 标签裁掉，ffprobe 与解码后时长均为
  300.00s；即使个别播放器不按 gapless 元数据裁剪，也只会多出几十毫秒的静音，不存在
  内容上的断点或爆音。）

### 母带与 App 内电平

- 目标 **-23 LUFS**（integrated，EBU R128 实测 -23.00），真峰值上限 -1.5 dBFS；
  四段都只做线性增益（实测真峰值 -7.4 / -5.8 / -3.1 / -5.2 dBFS，未触发软限幅），
  没有硬削波。安静、不抢翻页声。
- 在 `AmbienceMixer` 里，成品长音频与自定义音频使用同一档 4× 补偿
  （`_customBoost = 4.0`）：默认环境音音量 0.8 时 `total = 0.15 × 0.8 = 0.12`，
  实际播放增益 0.48（约 -6.4dB），即默认约 **-29.4 LUFS**；把环境音音量拉到 100%
  约 -27.4 LUFS。仍由设置里的「环境音音量」滑杆独立调节，不随「声音音量」变化。

### 每个场景的「情节」（时间点为脚本里的合成时刻）

- **雨夜书房**：0:00 中等雨势 → 约 1:30 最密 → 约 4:10 最疏 → 4:30 后回升到开头
  强度（首尾自然接上）。约 **1:43** 一声稍近的闷雷、**3:56** 一声更远的雷（低频
  隆隆，起音约 1.5s，不刺耳）；42 次屋檐滴水（约 1 次 / 7s）；细密雨点颗粒约 7300 粒。
- **炉火夜读**：炉膛低鸣（约 32–250Hz）+ 火焰中频 + 贴着窗缝的低风，约 1:40 最旺；
  约 1500 声细碎噼啪、90 声小爆响、6 次偶发大爆响（**0:47 / 1:43 / 1:58 / 2:41 /
  3:54 / 4:41**），以及 2 次柴块塌落的低沉「咚」（1:26 / 3:26）。
- **晨光窗边**：晨风 + 叶梢细响 + 室内暖底噪；31 句合成鸟鸣（tweet / warble / trill /
  peep / coo）——0–1 分钟零星且远，1–3 分钟更近、更密，3–5 分钟又退远；
  约 **0:37** 一声低音钟、**2:23** 与 **4:11** 各一小串远处风铃；鸟鸣只加很浅的院子回声。
- **旧图书馆**：老屋 room tone（28–140Hz 低鸣 + 空气声）；慢钟摆 1.2s 一次、共 250 下
  （嘀 / 嗒交替，首尾仍是 tick→tock）；6 次翻纸（0:31 / 1:13 / 1:59 / 2:50 / 3:34 /
  4:23）、5 次远处地板吱呀（0:47 / 1:36 / 2:34 / 3:42 / 4:44）、2 次远木闷响
  （2:17 / 4:12），整组加一层很浅的大厅回响。

### 已知边界

- 程序化合成追求「自然、安静、有起伏」，不是真实录音采样；听感上仍可能有合成痕迹。
  如果之后引入 Freesound / 其他 CC0 录音，请在本文件补上来源 URL、作者、许可与裁切参数。
- 事件时刻 / 随机种子固定，因此每次生成的 4 个文件是确定的；换 numpy 大版本时浮点
  末位可能略有差异，重新跑一遍脚本即可。
- 旧 `room_loop` / `wind_loop` / `bird_*` 是 0.1.x 的占位素材，来源未在本仓库登记；
  本次仅保留为 `classic` 默认场景，未做改动。
