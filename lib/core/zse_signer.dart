import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const String zhihuWebZse93 = '101_3_3.0';

/// 知乎 Web 端 x-zse-96 v2 签名算法（纯 Dart 移植自 Zhihu++ ZseSigner.kt / ZhihuFetchSignature.kt）。
abstract final class ZseSigner {
  static const List<int> _zk = [
    1170614578, 1024848638, 1413669199, 3951632832, 3528873006, 2921909214,
    4151847688, 3997739139, 1933479194, 3323781115, 3888513386, 460404854,
    3747539722, 2403641034, 2615871395, 2119585428, 2265697227, 2035090028,
    2773447226, 4289380121, 4217216195, 2200601443, 3051914490, 1579901135,
    1321810770, 456816404, 2903323407, 4065664991, 330002838, 3506006750,
    363569021, 2347096187,
  ];

  static const List<int> _zb = [
    20, 223, 245, 7, 248, 2, 194, 209, 87, 6, 227, 253, 240, 128, 222, 91,
    237, 9, 125, 157, 230, 93, 252, 205, 90, 79, 144, 199, 159, 197, 186, 167,
    39, 37, 156, 198, 38, 42, 43, 168, 217, 153, 15, 103, 80, 189, 71, 191,
    97, 84, 247, 95, 36, 69, 14, 35, 12, 171, 28, 114, 178, 148, 86, 182,
    32, 83, 158, 109, 22, 255, 94, 238, 151, 85, 77, 124, 254, 18, 4, 26,
    123, 176, 232, 193, 131, 172, 143, 142, 150, 30, 10, 146, 162, 62, 224, 218,
    196, 229, 1, 192, 213, 27, 110, 56, 231, 180, 138, 107, 242, 187, 54, 120,
    19, 44, 117, 228, 215, 203, 53, 239, 251, 127, 81, 11, 133, 96, 204, 132,
    41, 115, 73, 55, 249, 147, 102, 48, 122, 145, 106, 118, 74, 190, 29, 16,
    174, 5, 177, 129, 63, 113, 99, 31, 161, 76, 246, 34, 211, 13, 60, 68,
    207, 160, 65, 111, 82, 165, 67, 169, 225, 57, 112, 244, 155, 51, 236, 200,
    233, 58, 61, 47, 100, 137, 185, 64, 17, 70, 234, 163, 219, 108, 170, 166,
    59, 149, 52, 105, 24, 212, 78, 173, 45, 0, 116, 226, 119, 136, 206, 135,
    175, 195, 25, 92, 121, 208, 126, 139, 3, 75, 141, 21, 130, 98, 241, 40,
    154, 66, 184, 49, 181, 46, 243, 88, 101, 183, 8, 23, 72, 188, 104, 179,
    210, 134, 250, 201, 164, 89, 216, 202, 220, 50, 221, 152, 140, 33, 235, 214,
  ];

  static const String _alphabet =
      '6fpLRqJO8M/c3jnYxFkUVC4ZIG12SiH=5v0mXDazWBTsuw7QetbKdoPyAl+hN9rgE';
  static final Uint8List _key16 = Uint8List.fromList(
    utf8.encode('059053f7d15e01d7'),
  );

  static int _rotl32(int value, int shift) {
    final v = value & 0xFFFFFFFF;
    return (((v << shift) & 0xFFFFFFFF) | (v >>> (32 - shift))) & 0xFFFFFFFF;
  }

  static int _readU32Be(Uint8List b, int off) =>
      ((b[off] & 0xFF) << 24) |
      ((b[off + 1] & 0xFF) << 16) |
      ((b[off + 2] & 0xFF) << 8) |
      (b[off + 3] & 0xFF);

  static void _writeU32Be(int v, Uint8List out, int off) {
    final u = v & 0xFFFFFFFF;
    out[off] = (u >>> 24) & 0xFF;
    out[off + 1] = (u >>> 16) & 0xFF;
    out[off + 2] = (u >>> 8) & 0xFF;
    out[off + 3] = u & 0xFF;
  }

  static int _gTransform(int tt) {
    final u = tt & 0xFFFFFFFF;
    final te0 = (u >>> 24) & 0xFF;
    final te1 = (u >>> 16) & 0xFF;
    final te2 = (u >>> 8) & 0xFF;
    final te3 = u & 0xFF;
    final ti =
        ((_zb[te0] & 0xFF) << 24) |
        ((_zb[te1] & 0xFF) << 16) |
        ((_zb[te2] & 0xFF) << 8) |
        (_zb[te3] & 0xFF);
    return (ti ^
            _rotl32(ti, 2) ^
            _rotl32(ti, 10) ^
            _rotl32(ti, 18) ^
            _rotl32(ti, 24)) &
        0xFFFFFFFF;
  }

  static Uint8List _rBlock(Uint8List input16) {
    final tr = Uint32List(36);
    tr[0] = _readU32Be(input16, 0);
    tr[1] = _readU32Be(input16, 4);
    tr[2] = _readU32Be(input16, 8);
    tr[3] = _readU32Be(input16, 12);

    for (var i = 0; i < 32; i++) {
      final ta = _gTransform(tr[i + 1] ^ tr[i + 2] ^ tr[i + 3] ^ _zk[i]);
      tr[i + 4] = (tr[i] ^ ta) & 0xFFFFFFFF;
    }

    final out = Uint8List(16);
    _writeU32Be(tr[35], out, 0);
    _writeU32Be(tr[34], out, 4);
    _writeU32Be(tr[33], out, 8);
    _writeU32Be(tr[32], out, 12);
    return out;
  }

  static Uint8List _xBlocks(Uint8List data, Uint8List iv0) {
    var iv = iv0;
    final out = Uint8List(data.length);
    for (var off = 0; off < data.length; off += 16) {
      final mixed = Uint8List(16);
      for (var i = 0; i < 16; i++) {
        mixed[i] = data[off + i] ^ iv[i];
      }
      iv = _rBlock(mixed);
      out.setRange(off, off + 16, iv);
    }
    return out;
  }

  static String _customEncode(Uint8List bytesIn) {
    final rem = bytesIn.length % 3;
    final bytes = rem == 0
        ? bytesIn
        : Uint8List.fromList([...bytesIn, ...List.filled(3 - rem, 0)]);

    final out = StringBuffer();
    var i = 0;
    var p = bytes.length - 1;
    while (p >= 0) {
      var v = 0;

      final b0 = bytes[p] & 0xFF;
      final m0 = (58 >>> (8 * (i % 4))) & 0xFF;
      i += 1;
      v |= (b0 ^ m0) & 0xFF;

      final b1 = bytes[p - 1] & 0xFF;
      final m1 = (58 >>> (8 * (i % 4))) & 0xFF;
      i += 1;
      v |= ((b1 ^ m1) & 0xFF) << 8;

      final b2 = bytes[p - 2] & 0xFF;
      final m2 = (58 >>> (8 * (i % 4))) & 0xFF;
      i += 1;
      v |= ((b2 ^ m2) & 0xFF) << 16;

      out.write(_alphabet[v & 63]);
      out.write(_alphabet[(v >>> 6) & 63]);
      out.write(_alphabet[(v >>> 12) & 63]);
      out.write(_alphabet[(v >>> 18) & 63]);

      p -= 3;
    }
    return out.toString();
  }

  static String encryptZseV4(String input) {
    final raw = utf8.encode(input);
    final plain = <int>[210, 0, ...raw];
    final pad = 16 - (plain.length % 16);
    for (var i = 0; i < pad; i++) {
      plain.add(pad);
    }
    final plainBytes = Uint8List.fromList(plain);

    final first = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      first[i] = plainBytes[i] ^ _key16[i] ^ 42;
    }

    final c0 = _rBlock(first);
    final cipher = Uint8List(plainBytes.length);
    cipher.setRange(0, 16, c0);
    if (plainBytes.length > 16) {
      final rest = _xBlocks(plainBytes.sublist(16), c0);
      cipher.setRange(16, plainBytes.length, rest);
    }
    return _customEncode(cipher);
  }

  static String md5Hex(String input) =>
      md5.convert(utf8.encode(input)).toString();

  static String createZse96Header({
    String zse93 = zhihuWebZse93,
    required String url,
    required String dc0,
    String? body,
  }) {
    final afterScheme = url.contains('//') ? url.split('//').skip(1).join('//') : url;
    final slashIdx = afterScheme.indexOf('/');
    final pathname = slashIdx >= 0 ? afterScheme.substring(slashIdx) : '/';
    final parts = <String>[zse93, pathname, dc0, if (body != null) body];
    final signSource = parts.join('+');
    return '2.0_${encryptZseV4(md5Hex(signSource))}';
  }
}
