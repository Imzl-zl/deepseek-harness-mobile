/// P2P UDP 的字节层：包头、内层帧头与常量（规范 `docs/subsystems/p2p-direct.md` §3）。
///
/// 这一层只管**布局**，不碰密钥、不碰 socket：12 字节明文头（整头作 AEAD 的 AAD）与
/// 17 字节内层帧头（在密文里）。封包/解包与打洞包的 HMAC 在 `p2p_crypto.dart`
/// —— 与电脑侧 `connector/src/transport/p2p/codec.ts` 同一个分工。
///
/// **每个字节都由 `protocol/p2p-vectors.json` 钉住**：`app/test/p2p_vectors_test.dart`
/// 复现同一批断言（42 项，与 `protocol/verify-p2p-vectors.mjs` 的计数一致）。
/// 两侧算出的十六进制不一致时**不要以"能跑通"为准**，先对齐向量。
///
/// 本文件是**纯 Dart**：不许 import `dart:io` 或 `package:flutter/*`
/// （`node app/tools/verify-platform-boundary.mjs` 会拦）。
library;

import 'dart:typed_data';

/// 魔数 `0x4450`（ASCII `DP`）：第一道过滤，不认识就丢。
const int p2pMagic = 0x4450;

/// 协议版本。不认识的版本**静默丢弃**（UDP 上没有"拒绝"）。
const int p2pVersion = 1;

/// 明文头长度。
const int headerBytes = 12;

/// 内层帧头长度（加密保护）。
const int innerBytes = 17;

/// AEAD 认证标签长度。
const int tagBytes = 16;

/// 单包字节上限（低于 IPv4/IPv6 最小路径 MTU 1280）。
const int maxPacketBytes = 1200;

/// 单片业务载荷上限：`12 + 17 + 1140 + 16 = 1185 ≤ 1200`。
const int fragmentPayload = 1140;

/// 接收窗口（片），约 285 KB 在途。
const int recvWindow = 256;

/// 打洞包的 challenge 长度。
const int challengeBytes = 8;

/// 打洞包 HMAC 长度（HMAC-SHA256）。
const int punchMacBytes = 32;

/// 打洞包总长：`头(12) + challenge(8) + ts(8) + hmac(32)`。
const int punchPacketBytes = headerBytes + challengeBytes + 8 + punchMacBytes;

/// 报文类型（规范 §3.1）。
abstract final class P2pFlags {
  /// 打洞探针（明文 + HMAC）。
  static const int punch = 0x01;

  /// 打洞回执（明文 + HMAC）。
  static const int punchAck = 0x02;

  /// 业务片（AEAD）。
  static const int data = 0x10;

  /// 累计确认 + SACK（AEAD，无载荷）。
  static const int ack = 0x11;

  /// 保活请求（AEAD，无载荷）。
  static const int ping = 0x12;

  /// 保活应答（AEAD，无载荷）。
  static const int pong = 0x13;

  /// 关闭（AEAD，无载荷）。
  static const int fin = 0x14;
}

/// 分片位置（规范 §3.2）。
abstract final class P2pFrag {
  /// 单片（整行只有一片）。
  static const int single = 0;

  /// 首片。
  static const int first = 1;

  /// 中间片。
  static const int middle = 2;

  /// 尾片。
  static const int last = 3;
}

/// 12 字节明文头：`magic(2) | flags(1) | ver(1) | connId(4) | pktSeq(4)`（全大端）。
///
/// `connId` 用 32 位整数而不是字节数组：它是**值**（相等、比较、当键都按值），
/// 而报文里要的是那 4 个字节 —— 由 [connIdToBytes] / [encodeHeader] 负责。
class P2pHeader {
  const P2pHeader({
    required this.flags,
    required this.connId,
    required this.pktSeq,
    this.ver = p2pVersion,
  });

  final int flags;
  final int ver;
  final int connId;
  final int pktSeq;
}

/// 17 字节内层帧头：`streamSeq | ackSeq | sackMask | recvWin | fragFlag | payloadLen`。
class P2pInner {
  const P2pInner({
    required this.streamSeq,
    required this.ackSeq,
    required this.sackMask,
    required this.recvWin,
    required this.fragFlag,
    required this.payloadLen,
  });

  /// 本方向流序号（每片一个，从 0 起连续）。
  final int streamSeq;

  /// 我已连续收到的下一个序号（累计确认）。
  final int ackSeq;

  /// 选择确认位图：第 i 位 = `ackSeq + 1 + i` 是否已收到。
  final int sackMask;

  /// 接收窗口剩余（片）。
  final int recvWin;

  /// 分片位置（[P2pFrag] 之一）。
  final int fragFlag;

  /// 本片业务字节数（0 = 只有控制信息）。
  final int payloadLen;
}

/// `connId`（32 位整数）→ 4 字节大端。HKDF 的 salt 与 AEAD nonce 都用它。
Uint8List connIdToBytes(int connId) {
  _checkUint32(connId, 'connId');
  final out = Uint8List(4);
  ByteData.sublistView(out).setUint32(0, connId, Endian.big);
  return out;
}

/// 编一个 12 字节明文头。
///
/// `flags` / `ver` 是单字节字段，超范围直接抛 —— 悄悄截断会让对端看到另一个报文类型，
/// 而症状是"对端不认"，不是本地报错。
Uint8List encodeHeader(P2pHeader header) {
  if (header.flags < 0 || header.flags > 0xff) {
    throw RangeError.range(header.flags, 0, 0xff, 'flags');
  }
  if (header.ver < 0 || header.ver > 0xff) {
    throw RangeError.range(header.ver, 0, 0xff, 'ver');
  }
  _checkUint32(header.connId, 'connId');
  _checkUint32(header.pktSeq, 'pktSeq');
  final out = Uint8List(headerBytes);
  final view = ByteData.sublistView(out);
  view.setUint16(0, p2pMagic, Endian.big);
  view.setUint8(2, header.flags);
  view.setUint8(3, header.ver);
  view.setUint32(4, header.connId, Endian.big);
  view.setUint32(8, header.pktSeq, Endian.big);
  return out;
}

/// 解一个明文头。**魔数或版本不对返回 `null`**（调用方静默丢弃）。
P2pHeader? decodeHeader(Uint8List bytes) {
  if (bytes.length < headerBytes) return null;
  final view = ByteData.sublistView(bytes);
  if (view.getUint16(0, Endian.big) != p2pMagic) return null;
  final ver = view.getUint8(3);
  if (ver != p2pVersion) return null;
  return P2pHeader(
    flags: view.getUint8(2),
    ver: ver,
    connId: view.getUint32(4, Endian.big),
    pktSeq: view.getUint32(8, Endian.big),
  );
}

/// 编一个 17 字节内层帧头。
Uint8List encodeInner(P2pInner inner) {
  _checkUint32(inner.streamSeq, 'streamSeq');
  _checkUint32(inner.ackSeq, 'ackSeq');
  _checkUint32(inner.sackMask, 'sackMask');
  if (inner.recvWin < 0 || inner.recvWin > 0xffff) {
    throw RangeError.range(inner.recvWin, 0, 0xffff, 'recvWin');
  }
  if (inner.fragFlag < 0 || inner.fragFlag > 0xff) {
    throw RangeError.range(inner.fragFlag, 0, 0xff, 'fragFlag');
  }
  if (inner.payloadLen < 0 || inner.payloadLen > 0xffff) {
    throw RangeError.range(inner.payloadLen, 0, 0xffff, 'payloadLen');
  }
  final out = Uint8List(innerBytes);
  final view = ByteData.sublistView(out);
  view.setUint32(0, inner.streamSeq, Endian.big);
  view.setUint32(4, inner.ackSeq, Endian.big);
  view.setUint32(8, inner.sackMask, Endian.big);
  view.setUint16(12, inner.recvWin, Endian.big);
  view.setUint8(14, inner.fragFlag);
  view.setUint16(15, inner.payloadLen, Endian.big);
  return out;
}

/// 解一个内层帧头。长度不足返回 `null`。
P2pInner? decodeInner(Uint8List bytes) {
  if (bytes.length < innerBytes) return null;
  final view = ByteData.sublistView(bytes);
  return P2pInner(
    streamSeq: view.getUint32(0, Endian.big),
    ackSeq: view.getUint32(4, Endian.big),
    sackMask: view.getUint32(8, Endian.big),
    recvWin: view.getUint16(12, Endian.big),
    fragFlag: view.getUint8(14),
    payloadLen: view.getUint16(15, Endian.big),
  );
}

void _checkUint32(int value, String name) {
  if (value < 0 || value > 0xffffffff) {
    throw RangeError.range(value, 0, 0xffffffff, name);
  }
}
