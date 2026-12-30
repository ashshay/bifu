import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bifu/data/image_disk_cache.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/png_stream_encoder.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/long_image_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/qr_code_view.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 3×2 测试像素：第一行红/绿/蓝，第二行白/半透黑/灰。
final Uint8List _pixels = Uint8List.fromList(const [
  255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255,
  255, 255, 255, 255, 0, 0, 0, 128, 128, 128, 128, 255,
]);

final Uint8List _oneByOnePng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x60, 0xB8, 0xE7, 0xFF,
  0x1F, 0x00, 0x04, 0x7F, 0x01, 0xD2, 0x8F, 0x16,
  0x2E, 0xE1, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
  0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

List<List<int>> _chunksOf(Uint8List png, String type) {
  final result = <List<int>>[];
  var offset = 8;
  while (offset + 12 <= png.length) {
    final length = ByteData.sublistView(png, offset, offset + 4).getUint32(0);
    final name = ascii.decode(png.sublist(offset + 4, offset + 8));
    final data = png.sublist(offset + 8, offset + 8 + length);
    if (name == type) result.add(data);
    offset += 12 + length;
  }
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(ImageDiskCache.resetForTest);

  group('PngStreamEncoder', () {
    test('分两次写入仍能还原出原始 RGBA 像素', () {
      final encoder = PngStreamEncoder(width: 3, height: 2);
      encoder.addRgbaRows(Uint8List.sublistView(_pixels, 0, 12));
      encoder.addRgbaRows(Uint8List.sublistView(_pixels, 12));
      final png = encoder.finish();

      expect(png.sublist(0, 8), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      final header = _chunksOf(png, 'IHDR').single;
      final view = ByteData.sublistView(Uint8List.fromList(header));
      expect(view.getUint32(0), 3);
      expect(view.getUint32(4), 2);
      expect(header[8], 8);
      expect(header[9], 6);
      expect(_chunksOf(png, 'IEND'), hasLength(1));

      final compressed = <int>[];
      for (final chunk in _chunksOf(png, 'IDAT')) {
        compressed.addAll(chunk);
      }
      final raw = ZLibDecoder().convert(compressed);
      expect(raw.length, 2 * (1 + 3 * 4));
      expect(raw[0], 0);
      expect(raw[13], 2);

      final restored = <int>[];
      for (var row = 0; row < 2; row++) {
        final start = row * 13;
        final filter = raw[start];
        for (var i = 0; i < 12; i++) {
          final value = raw[start + 1 + i];
          final prev = row == 0 ? 0 : restored[(row - 1) * 12 + i];
          restored.add(filter == 0 ? value : (value + prev) & 0xFF);
        }
      }
      expect(restored, _pixels);
    });

    test('少写行 / 多写行 / 重复结束都会明确报错', () {
      final encoder = PngStreamEncoder(width: 3, height: 2);
      encoder.addRgbaRows(Uint8List.sublistView(_pixels, 0, 12));
      expect(encoder.finish, throwsStateError);

      final extra = PngStreamEncoder(width: 3, height: 1);
      expect(
        () => extra.addRgbaRows(_pixels, rowCount: 2),
        throwsArgumentError,
      );
      expect(
        () => extra.addRgbaRows(Uint8List(8), rowCount: 1),
        throwsArgumentError,
      );

      final done = PngStreamEncoder(width: 3, height: 2)
        ..addRgbaRows(_pixels);
      done.finish();
      expect(() => done.addRgbaRows(_pixels), throwsStateError);
      expect(done.finish, throwsStateError);
    });

    testWidgets('编码出的 PNG 能被 Flutter 解码器完整读回', (tester) async {
      final encoder = PngStreamEncoder(width: 3, height: 2)
        ..addRgbaRows(_pixels);
      final png = encoder.finish();
      await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(png);
        final frame = await codec.getNextFrame();
        final image = frame.image;
        expect(image.width, 3);
        expect(image.height, 2);
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        expect(
          data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          _pixels,
        );
        image.dispose();
        codec.dispose();
      });
    });
  });

  group('LongImagePage 导出几何', () {
    test('超长海报固定按 1080px 宽导出，不因高度降采样', () {
      const phone = Size(328, 6000);
      final phoneRatio = LongImagePage.exportPixelRatioFor(phone);
      expect(phoneRatio, closeTo(1080 / 328, 0.0001));
      expect((phone.width * phoneRatio).ceil(), 1080);

      const normal = Size(400, 900);
      const tall = Size(400, 15000);
      expect(LongImagePage.exportPixelRatioFor(normal), closeTo(2.7, 0.0001));
      expect(LongImagePage.exportPixelRatioFor(tall), closeTo(2.7, 0.0001));
    });

    test('分条带完整覆盖整张海报，最后一条贴到底边', () {
      const size = Size(400, 15000);
      final ratio = LongImagePage.exportPixelRatioFor(size);
      final bands = LongImagePage.exportBandsFor(size, ratio);
      final totalRows = (size.height * ratio).ceil();
      expect(
        bands.length,
        (totalRows / LongImagePage.exportBandPixelHeight).ceil(),
      );
      expect(
        bands.fold<int>(0, (sum, band) => sum + band.pixelRows),
        totalRows,
      );
      expect(bands.first.top, 0);
      expect(bands.last.bottom, size.height);
      for (var i = 0; i < bands.length; i++) {
        expect(
          bands[i].pixelRows,
          lessThanOrEqualTo(LongImagePage.exportBandPixelHeight),
        );
        if (i > 0) expect(bands[i].top, closeTo(bands[i - 1].bottom, 1e-9));
      }
    });
  });

  group('LongImagePage 渲染与交互', () {
    testWidgets('展示知乎回答完整海报并支持切换样式与页脚开关', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = BifuSettings(await SharedPreferences.getInstance());
      addTearDown(settings.dispose);

      const avatar = 'https://pic1.zhimg.com/v2-avatar.jpg';
      const pic = 'https://pic1.zhimg.com/v2-body.png';
      ImageDiskCache.seed(avatar, _oneByOnePng);
      ImageDiskCache.seed(pic, _oneByOnePng);

      const detail = ZhihuContentDetail(
        type: ZhihuItemType.answer,
        id: 123456,
        questionId: 654321,
        title: '如何评价流畅的长图生成体验？',
        author: ZhihuAuthor(
          id: 'u1',
          name: '知乎答主',
          avatarUrl: avatar,
          headline: 'Flutter 渲染引擎爱好者',
          badgeText: '优秀答主',
        ),
        contentHtml:
            '<p>第一段支持<strong>粗体</strong>和<code>行内代码</code>。</p>'
            '<pre><code class="language-dart">void main() =&gt; print("hello");</code></pre>'
            '<blockquote>这是一段引用内容</blockquote>'
            '<img src="$pic" data-original="$pic"/>'
            '<table><tr><th>项目</th><th>结论</th></tr><tr><td>清晰度</td><td>1080px</td></tr></table>',
        voteupCount: 1200,
        commentCount: 45,
        thanksCount: 88,
        ipInfo: 'IP 属地上海',
        shareUrl: 'https://www.zhihu.com/question/654321/answer/123456',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<BifuSettings>.value(
          value: settings,
          child: PrismApp(
            theme: bifuTheme(brightness: Brightness.light, accentArgb: 0xFF0066FF),
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, inner) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: inner ?? const SizedBox.shrink(),
            ),
            home: const LongImagePage(detail: detail),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('知乎回答'), findsOneWidget);
      expect(find.text('如何评价流畅的长图生成体验？'), findsOneWidget);
      expect(find.text('知乎答主'), findsOneWidget);
      expect(find.text('优秀答主'), findsOneWidget);
      expect(find.text('Flutter 渲染引擎爱好者'), findsOneWidget);
      expect(find.text('赞同 1200 · 评论 45 · 喜欢 88'), findsOneWidget);
      expect(find.byType(QrCodeView), findsOneWidget);
      // 静态海报不应把代码块或表格放进横向滚动容器，避免导出时右侧内容被裁掉。
      expect(
        find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.byType(SingleChildScrollView),
        ),
        findsNothing,
      );

      // 切换主题胶囊。
      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('跟随'));
      await tester.pumpAndSettle();

      // 开关二维码、互动数据、简介。
      await tester.tap(find.text('二维码'));
      await tester.pump();
      expect(find.byType(QrCodeView), findsNothing);

      await tester.tap(find.text('互动数据'));
      await tester.pump();
      expect(find.text('赞同 1200 · 评论 45 · 喜欢 88'), findsNothing);

      await tester.tap(find.text('简介'));
      await tester.pump();
      expect(find.text('Flutter 渲染引擎爱好者'), findsNothing);

      expect(tester.takeException(), isNull);
    });

    testWidgets('多图想法展示竖排与九宫格布局切换且不抛异常', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = BifuSettings(await SharedPreferences.getInstance());
      addTearDown(settings.dispose);

      const p1 = 'https://pic1.zhimg.com/v2-pin1.png';
      const p2 = 'https://pic1.zhimg.com/v2-pin2.png';
      ImageDiskCache.seed(p1, _oneByOnePng);
      ImageDiskCache.seed(p2, _oneByOnePng);

      const detail = ZhihuContentDetail(
        type: ZhihuItemType.pin,
        id: 777,
        title: '应隐藏的想法标题',
        contentHtml: '<p>今天拍了两张图</p>',
        images: [p1, p2],
        shareUrl: 'https://www.zhihu.com/pin/777',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<BifuSettings>.value(
          value: settings,
          child: PrismApp(
            theme: bifuTheme(brightness: Brightness.light, accentArgb: 0xFF0066FF),
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, inner) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: inner ?? const SizedBox.shrink(),
            ),
            home: const LongImagePage(detail: detail),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('知乎想法'), findsOneWidget);
      expect(find.text('应隐藏的想法标题'), findsNothing);
      expect(find.text('竖排'), findsOneWidget);
      expect(find.text('九宫格'), findsOneWidget);

      await tester.tap(find.text('九宫格'));
      await tester.pumpAndSettle();
      // 九宫格改为显式行布局（Row + Expanded + AspectRatio），不再用 GridView。
      expect(find.byType(GridView), findsNothing);
      expect(find.byType(AspectRatio), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('滚动视口外的条带也能从 RepaintBoundary 图层单独取出', (tester) async {
    final key = GlobalKey();
    const colors = [
      Color(0xFFFF0000),
      Color(0xFF00FF00),
      Color(0xFF0000FF),
      Color(0xFFFFFF00),
    ];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 100,
            height: 100,
            child: ClipRect(
              child: SingleChildScrollView(
                child: RepaintBoundary(
                  key: key,
                  child: SizedBox(
                    width: 100,
                    height: 400,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final color in colors)
                          Expanded(child: ColoredBox(color: color)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    expect(boundary.size, const Size(100, 400));
    final layer = boundary.debugLayer! as OffsetLayer;
    await tester.runAsync(() async {
      final image = await layer.toImage(
        const Rect.fromLTWH(0, 200, 100, 100),
        pixelRatio: 2.0,
      );
      expect(image.width, 200);
      expect(image.height, 200);
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      final bytes = data!.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final center = (100 * 200 + 100) * 4;
      expect(bytes.sublist(center, center + 4), [0, 0, 255, 255]);
      image.dispose();
    });
  });
}
