import 'package:deer/core/share_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildArticleShareText', () {
    test('标题和链接都有时，末尾直接追加落款', () {
      expect(
        buildArticleShareText(
          title: '文章标题',
          link: 'https://example.com/a',
        ),
        '文章标题\nhttps://example.com/a\n[deer]',
      );
    });

    test('没有链接时只保留标题和落款', () {
      expect(
        buildArticleShareText(title: '文章标题'),
        '文章标题\n[deer]',
      );
    });

    test('标题和链接的首尾空白会被清理', () {
      expect(
        buildArticleShareText(
          title: '  文章标题  ',
          link: '  https://example.com/a  ',
        ),
        '文章标题\nhttps://example.com/a\n[deer]',
      );
      expect(
        buildArticleShareText(title: '文章标题', link: '   '),
        '文章标题\n[deer]',
      );
    });

    test('标题和链接都为空时退化为只剩落款', () {
      expect(buildArticleShareText(title: ''), '[deer]');
      expect(buildArticleShareText(title: '  ', link: '  '), '[deer]');
    });
  });
}
