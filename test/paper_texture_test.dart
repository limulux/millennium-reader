import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/render/texture_store.dart';
import 'package:paper_book_reader/theme/paper_texture.dart';

/// 1.0「书页材质」回归：旧 6 个纸纹的 index 是用户偏好的持久化值，不能动；
/// 新增 6 种只能追加。贴图必须真实存在、是 512 灰度 PNG、观感克制。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const legacy = <PaperTexture>[
    PaperTexture.plain,
    PaperTexture.fine,
    PaperTexture.xuan,
    PaperTexture.grain,
    PaperTexture.ribbed,
    PaperTexture.kraft,
  ];
  const added = <PaperTexture>[
    PaperTexture.laid,
    PaperTexture.cotton,
    PaperTexture.linen,
    PaperTexture.parchment,
    PaperTexture.smooth,
    PaperTexture.bamboo,
  ];
  const legacyLabels = ['素面', '细纸', '宣纸', '粗纸', '罗纹', '牛皮'];
  const addedLabels = ['帘纹', '棉纸', '亚麻', '羊皮', '道林', '竹纸'];

  int u32(Uint8List b, int offset) =>
      (b[offset] << 24) |
      (b[offset + 1] << 16) |
      (b[offset + 2] << 8) |
      b[offset + 3];

  /// 解码贴图，按 rawRgba 求灰度均值 / 标准差（与 TextureStore / neutralFilter 同口径）。
  Future<({int width, int height, double mean, double std})> decodeStats(
      String asset) async {
    final bytes = File(asset).readAsBytesSync();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final px = data!.buffer.asUint8List();
      var sum = 0.0;
      var sumSq = 0.0;
      var n = 0;
      for (var i = 0; i + 3 < px.length; i += 4) {
        final l =
            (0.299 * px[i] + 0.587 * px[i + 1] + 0.114 * px[i + 2]) / 255.0;
        sum += l;
        sumSq += l * l;
        n++;
      }
      final mean = n == 0 ? 0.0 : sum / n;
      final variance = n == 0 ? 0.0 : (sumSq / n - mean * mean);
      return (
        width: image.width,
        height: image.height,
        mean: mean,
        std: variance <= 0 ? 0.0 : math.sqrt(variance),
      );
    } finally {
      image.dispose();
      codec.dispose();
    }
  }

  group('PaperTexture 兼容性（旧偏好索引不能错位）', () {
    test('旧 6 个纸纹的顺序与 index 保持不变', () {
      for (var i = 0; i < legacy.length; i++) {
        expect(PaperTexture.values[i], legacy[i], reason: 'index $i 不能变');
        expect(legacy[i].index, i);
      }
      expect(legacy.map((t) => t.label).toList(), legacyLabels);
    });

    test('1.0 新增 6 种追加在末尾（总数量 >= 10）', () {
      expect(PaperTexture.values.length, greaterThanOrEqualTo(10));
      expect(PaperTexture.values.length, greaterThanOrEqualTo(12));
      for (var i = 0; i < added.length; i++) {
        expect(PaperTexture.values[6 + i], added[i], reason: '新增项只能追加');
        expect(added[i].index, 6 + i);
      }
      expect(added.map((t) => t.label).toList(), addedLabels);
    });

    test('label 全部非空且不重复', () {
      final labels = PaperTexture.values.map((t) => t.label).toList();
      expect(labels.where((l) => l.trim().isEmpty), isEmpty);
      expect(labels.toSet().length, labels.length);
    });
  });

  group('纸纹贴图资源', () {
    test('每个非素面纸纹都有唯一的 asset，素面不加载贴图', () {
      expect(PaperTexture.plain.asset, isNull);
      expect(PaperTexture.plain.strengthScale, 0);

      final assets = <String>[];
      for (final t in PaperTexture.values) {
        if (t == PaperTexture.plain) continue;
        final asset = t.asset;
        expect(asset, isNotNull, reason: '${t.name} 缺 asset');
        expect(asset, startsWith('assets/textures/paper_'));
        expect(asset, endsWith('.png'));
        final file = File(asset!);
        expect(file.existsSync(), isTrue, reason: '$asset 不存在');
        expect(file.lengthSync(), greaterThan(30 * 1024),
            reason: '$asset 太小，疑似占位图');
        assets.add(asset);
      }
      expect(assets.toSet().length, assets.length, reason: '不同纸纹不能共用同一张贴图');
    });

    test('新增六张都是 512×512、8bit 灰度 PNG（color type 0）', () {
      for (final t in added) {
        final bytes = File(t.asset!).readAsBytesSync();
        expect(bytes.sublist(0, 8),
            <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
            reason: '${t.name} 不是 PNG');
        expect(String.fromCharCodes(bytes.sublist(12, 16)), 'IHDR');
        expect(u32(bytes, 16), 512, reason: '${t.name} 宽度');
        expect(u32(bytes, 20), 512, reason: '${t.name} 高度');
        expect(bytes[24], 8, reason: '${t.name} 位深');
        expect(bytes[25], 0, reason: '${t.name} PNG color type 应为灰度 0');
        // 必须是 512 的整倍周期纹理（程序化部分全部 512 周期，配 mirror 无缝）。
        expect(bytes[28], 0, reason: '${t.name} 应为非隔行 PNG');
      }
    });

    test('既有纸纹也必须可解码、为正方形（细纸 1.0.5 起为 512 灰度）', () async {
      for (final t in legacy.where((t) => t != PaperTexture.plain)) {
        final s = await decodeStats(t.asset!);
        expect(s.width, s.height, reason: '${t.name} 需为正方形');
        expect(s.width, greaterThanOrEqualTo(512), reason: '${t.name} 尺寸');
      }
    });

    test('新增六张可被 Flutter 解码，尺寸 512 且亮度/对比度落在克制区间', () async {
      for (final t in added) {
        final s = await decodeStats(t.asset!);
        expect(s.width, 512, reason: '${t.name} 宽');
        expect(s.height, 512, reason: '${t.name} 高');
        // 均值归一到同一亮度档：不整张压暗（否则页面会发灰）。
        expect(s.mean, inInclusiveRange(0.50, 0.63),
            reason: '${t.name} mean=${s.mean}');
        // 对比度不能太猛；最高一档也不超过旧贴图的 0.223。
        expect(s.std, inInclusiveRange(0.05, 0.21),
            reason: '${t.name} std=${s.std}');
        // 相对起伏 < 0.36（旧贴图 0.34–0.41），避免抢正文。
        expect(s.std / s.mean, lessThan(0.36), reason: '${t.name} 相对对比过强');
      }
      final smooth = await decodeStats(PaperTexture.smooth.asset!);
      expect(smooth.std, lessThanOrEqualTo(0.09), reason: '道林纸应几乎平');
      final parchment = await decodeStats(PaperTexture.parchment.asset!);
      expect(parchment.std, greaterThanOrEqualTo(0.15), reason: '羊皮旧纸应看得出斑驳');
    });

    test('TextureStore 能按枚举加载全部纸纹并计算均值', () async {
      await TextureStore.ensure();
      expect(TextureStore.ready, isTrue);
      for (final t in PaperTexture.values) {
        final image = TextureStore.paperFor(t);
        if (t == PaperTexture.plain) {
          expect(image, isNull);
          expect(TextureStore.paperMeanFor(t), 1.0);
          continue;
        }
        expect(image, isNotNull, reason: '${t.name} 未加载');
        expect(image!.width, image.height);
        expect(image.width, greaterThanOrEqualTo(512));
        final mean = TextureStore.paperMeanFor(t);
        expect(mean, inInclusiveRange(0.45, 0.75),
            reason: '${t.name} 均值异常: $mean');
      }
      // 原有静态别名仍指向「细纸」，环境光/开书场景不受新增枚举影响。
      expect(
          TextureStore.paperFor(PaperTexture.fine), same(TextureStore.paper));
      expect(
          TextureStore.paperMeanFor(PaperTexture.fine), TextureStore.paperMean);
    });
  });

  group('观感参数（不抢正文）', () {
    test('新增纸纹 strengthScale / tileScale 在合理范围', () {
      for (final t in added) {
        expect(t.strengthScale, inInclusiveRange(0.5, 1.0),
            reason: '${t.name} strength');
        expect(t.tileScale, inInclusiveRange(0.5, 0.95),
            reason: '${t.name} tile');
      }
    });

    test('羊皮稍强、道林最弱，棉纸/竹纸等居中', () {
      final parchment = PaperTexture.parchment.strengthScale;
      final smooth = PaperTexture.smooth.strengthScale;
      for (final t in added) {
        if (t == PaperTexture.parchment) continue;
        expect(parchment, greaterThan(t.strengthScale),
            reason: '羊皮应比 ${t.name} 稍强');
      }
      expect(smooth, lessThan(PaperTexture.laid.strengthScale));
      expect(smooth, lessThan(PaperTexture.linen.strengthScale));
      expect(smooth, lessThan(PaperTexture.bamboo.strengthScale));
    });

    test('有效明暗调制低于旧纸里最强的牛皮，不抢正文', () async {
      // 与 PaperFinish 同口径：strength = fiberStrength(0.20) * 0.8 * strengthScale。
      const fiberStrength = 0.20;
      Future<double> effect(PaperTexture t) async {
        final s = await decodeStats(t.asset!);
        return fiberStrength * 0.8 * t.strengthScale * (s.std / s.mean);
      }

      final kraft = await effect(PaperTexture.kraft);
      for (final t in added) {
        final e = await effect(t);
        expect(e, lessThan(kraft), reason: '${t.name} 的有效调制 $e 不应超过牛皮 $kraft');
        expect(e, lessThan(0.055), reason: '${t.name} 的有效调制 $e 偏强');
      }
      final smooth = await effect(PaperTexture.smooth);
      expect(smooth, lessThan(0.02), reason: '道林纸应最无感');
      final parchment = await effect(PaperTexture.parchment);
      expect(parchment, greaterThan(0.03), reason: '羊皮旧纸应能被看出');
    });
  });

  test('SOURCES.md 记录新增贴图来源、ambientCG CC0 与处理说明', () {
    final sources = File('assets/textures/SOURCES.md');
    expect(sources.existsSync(), isTrue);
    final text = sources.readAsStringSync();
    expect(text, contains('ambientCG'));
    expect(text, contains('CC0'));
    for (final t in added) {
      expect(text, contains('paper_${t.name}.png'),
          reason: 'SOURCES.md 漏了 ${t.name}');
      expect(text, contains(t.label), reason: 'SOURCES.md 漏了 ${t.name} 的中文名');
    }
    for (final id in [
      'Paper001',
      'Paper002',
      'Paper006',
      'Fabric036',
      'Leather023',
      'Leather025'
    ]) {
      expect(text, contains(id), reason: 'SOURCES.md 漏了素材 $id');
    }
    // 旧 6 张也必须在来源表里交代（本轮未改动）。
    for (final name in [
      'paper_fiber',
      'paper_xuan',
      'paper_grain',
      'paper_ribbed',
      'paper_kraft'
    ]) {
      expect(text, contains(name));
    }
  });
}
