# 资源与许可

本仓库**不包含**任何受版权保护的书籍、插图或样书。首次启动为空书架，读者导入自己合法拥有的 EPUB / TXT / HTML / Markdown / DOCX / FB2 / RTF 即可。

## 字体

- `assets/fonts/NotoSerifCJKsc-Regular.otf`：思源宋体（Noto Serif CJK SC），SIL Open Font License 1.1，许可证见 `assets/fonts/NotoSerif-LICENSE.txt`。
- 为控制体积，已用 fonttools 重建子集：GB2312 全集 + 常用标点符号 + 项目文案字符（约 14,313 字形 / 8,063 码位，4.5 MB）。
- 必须内置：Flutter Web 无法访问系统字体，生僻字依赖内置子集才能正确显示。

## 贴图

- `assets/textures/`：12 种纸纹（`paper_*.png`）、木纹（`wood_walnut.webp`）、布纹（`cloth_linen.webp`）。
- 贴图只提供灰度明暗细节，颜色由主题决定（`PaperFinish` 按均值归一后 multiply 叠加）。
- 来源与处理见 `assets/textures/SOURCES.md`：部分来自 [ambientCG](https://ambientcg.com)（CC0 1.0），其余为程序化生成；生成脚本为 `tools/make_paper_textures.py`。

## 音频

- `assets/audio/page/`：翻页、掀起、落定、合书采样，裁切自 Wikimedia Commons 公共领域录音。
- `assets/audio/ui/`：取书、翻开封面、归架音效，来自 Freesound 的 CC0 录音（MasterSuite、Caitlin_100、Joao_Janz）。
- `assets/audio/ambience/`：5 个环境音场景。其中「雨夜书房 / 炉火夜读 / 晨光窗边 / 旧图书馆」由 `tools/generate_ambience_scenes.py` 程序化合成，无第三方素材；「纸间风声」由 `room_loop`、`wind_loop`、`bird_*` 三层实时混音。
- 逐条来源、裁切区间与响度参数见 `assets/audio/SOURCES.md`。

## 着色器

- `shaders/ambient_light.frag`：全屏环境光影（固定光源方向的纸面叶影与暖斑），低频重绘。

## 想内置自己的样书？

1. 把 EPUB 放到 `assets/books/`（该目录默认不存在，需要自己创建）；
2. 在 `pubspec.yaml` 的 `flutter.assets` 中声明该文件；
3. 在 `lib/library/reader_library.dart` 的 `builtinBooks` 中登记 `BuiltinBookSpec`；
4. 确认你拥有该书的合法分发权。

`tools/export_sample_test.dart` 与 `test/sample_book_test.dart` 用于从本地合法 EPUB 导出测试数据到 `assets/demo/`（该目录已被 `.gitignore` 忽略，不会进入版本库）。
