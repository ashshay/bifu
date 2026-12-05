import 'package:bifu/core/html_ast.dart';
import 'package:bifu/core/zhihu_links.dart';
import 'package:bifu/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('知乎视频链接路由', () {
    test('www.zhihu.com/video/{id} 解析为 ZhihuVideoTarget', () {
      final target = resolveZhihuLink('https://www.zhihu.com/video/1234567890');
      expect(target, isA<ZhihuVideoTarget>());
      expect((target! as ZhihuVideoTarget).videoId, '1234567890');
    });

    test('zvideo 与 video.zhihu.com 宿主同样解析为视频', () {
      final a = resolveZhihuLink('https://www.zhihu.com/zvideo/99887766');
      final b = resolveZhihuLink('https://video.zhihu.com/video/99887766');
      expect((a! as ZhihuVideoTarget).videoId, '99887766');
      expect((b! as ZhihuVideoTarget).videoId, '99887766');
    });
  });

  group('ZhihuVideoPlayInfo', () {
    test('按码率挑选最高清 mp4 直链', () {
      final info = ZhihuVideoPlayInfo.fromPlayInfo({
        'video_play': {
          'duration': 83,
          'playlist': {
            'mp4': [
              {
                'bitrate': 360,
                'width': 640,
                'height': 360,
                'url': ['https://cdn.example.com/360.mp4'],
              },
              {
                'bitrate': 1080,
                'width': 1920,
                'height': 1080,
                'url': ['https://cdn.example.com/1080.mp4'],
              },
              {
                'bitrate': 720,
                'width': 1280,
                'height': 720,
                'url': ['https://cdn.example.com/720.mp4'],
              },
            ],
          },
        },
      });
      expect(info.url, 'https://cdn.example.com/1080.mp4');
      expect(info.bitrate, 1080);
      expect(info.width, 1920);
      expect(info.height, 1080);
      // 秒 → 毫秒
      expect(info.durationMs, 83000);
      expect(info.aspectRatio, closeTo(16 / 9, 0.001));
      expect(info.isEmpty, isFalse);
    });

    test('兼容旧版 hd/sd play_url 结构', () {
      final info = ZhihuVideoPlayInfo.fromPlayInfo({
        'video_play': {
          'playlist': {
            'hd': {'play_url': 'https://cdn.example.com/hd.mp4', 'width': 1280},
          },
        },
        'title': '旧结构视频',
      });
      expect(info.url, 'https://cdn.example.com/hd.mp4');
      expect(info.title, '旧结构视频');
    });

    test('无可用地址时 isEmpty 为真', () {
      final info = ZhihuVideoPlayInfo.fromPlayInfo({
        'video_play': <String, dynamic>{},
      });
      expect(info.isEmpty, isTrue);
      expect(info.aspectRatio, closeTo(16 / 9, 0.001));
    });
  });

  group('视频页 HTML 兜底解析', () {
    test('play_url 转义斜杠被还原', () {
      final url = extractZhihuVideoUrlFromHtml(
        'window.__INITIAL_STATE__={"video_play":{"playlist":{"hd":'
        '{"play_url":"https:\\/\\/vdn.example.com\\/abc.mp4?x=1&amp;y=2"}}}}',
      );
      expect(url, 'https://vdn.example.com/abc.mp4?x=1&y=2');
    });

    test('playlist url 数组取首个 mp4', () {
      final url = extractZhihuVideoUrlFromHtml(
        '{"video_play":{"playlist":{"mp4":[{"bitrate":720,'
        '"url":["https://vdn.example.com/720.mp4"]}]}}}',
      );
      expect(url, 'https://vdn.example.com/720.mp4');
    });

    test('没有可用直链时返回空串', () {
      expect(extractZhihuVideoUrlFromHtml('<html></html>'), isEmpty);
      expect(extractZhihuVideoUrlFromHtml(''), isEmpty);
    });
  });

  group('正文视频解析', () {    test('a.video-box 解析为 VideoBlock', () {
      final parsed = parseZhihuHtml(
        '<p>正文</p><a class="video-box" href="https://www.zhihu.com/video/1234567890" '
        'data-lens-id="1234567890" data-poster="https://pic.example.com/p.jpg">'
        '<span class="video-box-title">视频标题</span></a>',
      );
      final blocks = parsed.blocks.whereType<VideoBlock>().toList();
      expect(blocks, hasLength(1));
      expect(blocks.first.videoId, '1234567890');
      expect(blocks.first.title, '视频标题');
      expect(blocks.first.coverUrl, 'https://pic.example.com/p.jpg');
    });

    test('iframe 内嵌视频解析为 VideoBlock', () {
      final parsed = parseZhihuHtml(
        '<iframe src="https://www.zhihu.com/video/9876543210" '
        'data-title="内嵌视频"></iframe>',
      );
      final blocks = parsed.blocks.whereType<VideoBlock>().toList();
      expect(blocks, hasLength(1));
      expect(blocks.first.videoId, '9876543210');
      expect(blocks.first.title, '内嵌视频');
    });

    test('携带 data-video-id 的播放器容器解析为 VideoBlock', () {
      final parsed = parseZhihuHtml(
        '<div class="VideoAnswerPlayer" data-video-id="5555" '
        'data-poster="https://pic.example.com/cover.jpg">'
        '<div class="video-box-title">容器标题</div></div>',
      );
      final blocks = parsed.blocks.whereType<VideoBlock>().toList();
      expect(blocks, hasLength(1));
      expect(blocks.first.videoId, '5555');
      expect(blocks.first.title, '容器标题');
      expect(blocks.first.coverUrl, 'https://pic.example.com/cover.jpg');
    });
  });
}
