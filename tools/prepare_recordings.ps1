param(
  [string]$Turning = '.tmp/audio-source/turning.ogg',
  [string]$Book = '.tmp/audio-source/old-book.ogg'
)
$ErrorActionPreference = 'Stop'
# 来源与许可见 assets/audio/SOURCES.md。
$clips = @(
  @($Turning, '1.05', '0.85', 'page/record_turn_1.wav'),
  @($Book, '3.53', '0.64', 'page/record_turn_2.wav'),
  @($Book, '9.05', '0.65', 'page/record_turn_3.wav'),
  @($Book, '15.85', '0.64', 'page/record_turn_4.wav'),
  @($Book, '17.52', '0.70', 'page/record_turn_5.wav'),
  @($Book, '22.68', '1.20', 'page/record_turn_6.wav'),
  @($Book, '2.54', '0.30', 'page/record_lift_1.wav'),
  @($Book, '16.45', '0.23', 'page/record_lift_2.wav'),
  @($Book, '27.15', '0.36', 'page/record_lift_3.wav'),
  @($Book, '3.78', '0.32', 'page/record_settle_1.wav'),
  @($Book, '16.02', '0.28', 'page/record_settle_2.wav'),
  @($Book, '18.68', '0.30', 'page/record_settle_3.wav'),
  @($Book, '67.85', '1.30', 'ui/record_close_1.wav'),
  @($Book, '68.10', '1.55', 'ui/record_close_2.wav'),
  @($Book, '70.10', '1.30', 'ui/record_close_3.wav')
)
foreach ($clip in $clips) {
  $duration = [double]::Parse($clip[2], [Globalization.CultureInfo]::InvariantCulture)
  $fadeOut = ($duration - 0.045).ToString('0.000', [Globalization.CultureInfo]::InvariantCulture)
  $filter = "highpass=f=70,volume=2,alimiter=limit=0.85:level=false,afade=t=in:st=0:d=0.015,afade=t=out:st=${fadeOut}:d=0.045"
  & ffmpeg -hide_banner -loglevel error -y -ss $clip[1] -i $clip[0] -t $clip[2] -af $filter -ar 44100 -ac 1 -c:a pcm_s16le "assets/audio/$($clip[3])"
  if ($LASTEXITCODE -ne 0) { throw "音频处理失败 $($clip[3])" }
}

# —— 响度规范化（默认更响的翻页声）——
# 裁切后的原始样本峰值只有 0.04–0.25，手机上要把媒体音量开很大才听得清。
# 统一做单遍 loudnorm：约 -16 LUFS、真峰值 -1.2 dBTP，翻页 / 掀起 / 落定 /
# 合书都明显变响，彼此响度也接近。这里只处理 record_*；book_close_* 保留原样，
# 下面派生书架音效时会自己再做 loudnorm。
# 说明：对已经生成好的 wav（不需要重新裁切）也可以单独重跑这一段，
# 以 assets/audio 为工作目录在工程根执行即可（原地替换）。
$loudnorm = 'loudnorm=I=-16:TP=-1.2:LRA=7'
$loudFiles = @(
  'page/record_turn_1.wav', 'page/record_turn_2.wav', 'page/record_turn_3.wav',
  'page/record_turn_4.wav', 'page/record_turn_5.wav', 'page/record_turn_6.wav',
  'page/record_lift_1.wav', 'page/record_lift_2.wav', 'page/record_lift_3.wav',
  'page/record_settle_1.wav', 'page/record_settle_2.wav', 'page/record_settle_3.wav',
  'ui/record_close_1.wav', 'ui/record_close_2.wav', 'ui/record_close_3.wav'
)
foreach ($name in $loudFiles) {
  $target = "assets/audio/$name"
  $tmp = "$target.loudnorm.tmp.wav"
  & ffmpeg -hide_banner -loglevel error -y -i $target -af $loudnorm -ar 44100 -ac 1 -c:a pcm_s16le $tmp
  if ($LASTEXITCODE -ne 0) {
    Remove-Item -Force $tmp -ErrorAction SilentlyContinue
    throw "响度规范化失败 $name"
  }
  Move-Item -Force $tmp $target
}

# —— 书架音效（取书 / 翻开封面 / 归架），全部放进 assets/audio/ui/ ——
# pubspec 已整目录声明，无需新增条目。
#
# 0.2.5 的教训：从 record_lift_* 派生的取书声像翻页；lavfi 合成的 whoosh / fwump
# 又被嫌不好听。0.2.6 改为真实录音（Freesound，全部 CC0；见 SOURCES.md）。
# 源文件放在 .tmp/audio-source/（不进包），可从 SOURCES.md 的链接重新下载。
#
# 取书 / 抽出：
#   shelf_pull_1 ← MasterSuite《book pullout》(Freesound 667384) 0–0.37s 全段
#   shelf_pull_2 ← Caitlin_100《Pulling books from a bookcase》(365527) 0.22–0.86s
# 翻开封面：
#   shelf_open_1 ← Joao_Janz《Lrg_Hard_Open_01.wav》(552961) 0.20–0.95s（软限幅）
#   shelf_open_2 ← Joao_Janz《Large_XtraThick_Hard_Open_07.wav》(552980) 1.42–2.32s
# 前四段只裁切 + 首尾淡入淡出 + 按目标 RMS 归一 + 限幅；不引用 record_* 素材。
# 归架（shelf_shelve_1..2）：仍从 book_close_1/2（落定 thud）派生，压低一点。
$pull1 = '.tmp/audio-source/book-pullout.mp3'
$pull2 = '.tmp/audio-source/pulling-books-from-bookcase.mp3'
$open1 = '.tmp/audio-source/lrg-hard-open-01.mp3'
$open2 = '.tmp/audio-source/large-xtrathick-hard-open-07.mp3'

# 取书 1：0.37s（667384 全段，RMS≈0.060 / peak≈0.34）
& ffmpeg -hide_banner -loglevel error -y -i $pull1 `
  -af "volume=4.97dB,afade=t=in:st=0:d=0.015,afade=t=out:st=0.28:d=0.09" `
  -ar 44100 -ac 1 -c:a pcm_s16le "assets/audio/ui/shelf_pull_1.wav"
if ($LASTEXITCODE -ne 0) { throw "取书音效处理失败 shelf_pull_1.wav" }

# 取书 2：0.64s（365527 第 0.22–0.86s，RMS≈0.060 / peak≈0.42）
& ffmpeg -hide_banner -loglevel error -y -ss 0.22 -t 0.64 -i $pull2 `
  -af "volume=-1.49dB,afade=t=in:st=0:d=0.015,afade=t=out:st=0.55:d=0.09" `
  -ar 44100 -ac 1 -c:a pcm_s16le "assets/audio/ui/shelf_pull_2.wav"
if ($LASTEXITCODE -ne 0) { throw "取书音效处理失败 shelf_pull_2.wav" }

# 翻开封面 1：0.75s（552961 第 0.20–0.95s，提升后 tanh 软限幅到 0.80，RMS≈0.057）
& ffmpeg -hide_banner -loglevel error -y -ss 0.20 -t 0.75 -i $open1 `
  -af "volume=13.07dB,asoftclip=type=tanh:threshold=0.80:output=0.80,afade=t=in:st=0:d=0.015,afade=t=out:st=0.66:d=0.09" `
  -ar 44100 -ac 1 -c:a pcm_s16le "assets/audio/ui/shelf_open_1.wav"
if ($LASTEXITCODE -ne 0) { throw "封面翻开音效处理失败 shelf_open_1.wav" }

# 翻开封面 2：0.90s（552980 第 1.42–2.32s，RMS≈0.055 / peak≈0.77）
& ffmpeg -hide_banner -loglevel error -y -ss 1.42 -t 0.90 -i $open2 `
  -af "volume=6.43dB,afade=t=in:st=0:d=0.015,afade=t=out:st=0.81:d=0.09" `
  -ar 44100 -ac 1 -c:a pcm_s16le "assets/audio/ui/shelf_open_2.wav"
if ($LASTEXITCODE -ne 0) { throw "封面翻开音效处理失败 shelf_open_2.wav" }
# 归架：book_close_1/2 的落定 thud，压低一点
$shelfClips = @(
  @('ui/book_close_1.wav', 'loudnorm=I=-16:TP=-1.2:LRA=7,volume=-4dB,alimiter=limit=0.85:level=false:attack=3:release=60', 'ui/shelf_shelve_1.wav'),
  @('ui/book_close_2.wav', 'loudnorm=I=-16:TP=-1.2:LRA=7,volume=-4dB,alimiter=limit=0.85:level=false:attack=3:release=60', 'ui/shelf_shelve_2.wav')
)
foreach ($clip in $shelfClips) {
  & ffmpeg -hide_banner -loglevel error -y -i "assets/audio/$($clip[0])" -af $clip[1] -ar 44100 -ac 1 -c:a pcm_s16le "assets/audio/$($clip[2])"
  if ($LASTEXITCODE -ne 0) { throw "书架音效处理失败 $($clip[2])" }
}

