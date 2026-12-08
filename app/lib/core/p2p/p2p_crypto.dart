/// P2P 的密码学层：密钥派生、AEAD 封/解包、打洞包的 HMAC（规范 §3、§4.2）。
///
/// ## 三把密钥，一个来源
///
/// 全部从 32 字节 `punchKey`（`p2p.negotiate` 的明文 base64url，只在 E2EE 通道内过线）
/// 经 HKDF-SHA256 派生，`salt = connId` 的 4 字节，三个 `info` 域分隔：
/// `kPunch` / `kA2B` / `kB2A`。它们与业务层的 E2EE 密钥**完全隔离**。
///
/// ## nonce 不复用
///
/// `nonce = connId(4) ‖ pktSeq(4) ‖ 0(4)`，唯一性由"每方向一把密钥 + connId 每次会话
/// 新随机 + pktSeq 不重用"三者共同保证（与 `remote-channel.md` §4.2 的 `fc` 同一条纪律）。
/// 打洞包不加密但有认证：`HMAC-SHA256(kPunch, 头12B ‖ challenge ‖ ts)` ——
/// 打洞阶段还没确认对端就是那个人，用 AEAD 会先要求 nonce 纪律。
///
/// ## `cryptography` 的坑（两处，都别假设它替我们做）
///
/// 1. `AesGcm` 把 tag **单独返回**（`SecretBox.mac`），不接受内嵌 tag 的密文 ——
///    所以线格式的 `密文 ‖ tag` 是我们自己拼、自己拆的。
/// 2. 它把 HKDF 的 `salt` 叫 `nonce`（KDF 的通用参数名），复用 `core/crypto.dart`
///    的 [hkdf] 而不是再写一遍这个映射。
///
/// 本文件是**纯 Dart**：不许 import `dart:io` 或 `package:flutter/*`。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../crypto.dart' show hkdf;
import 'p2p_packet.dart';

/// 谁发起了这次打洞（`p2p.negotiate` 的发送方 = A）。
///
/// 方向由"谁发起"决定，不按"客户端/服务端"分：两端都既发又收。
enum P2pRole {
  /// 发起方（手机）。
  initiator,

  /// 应答方（电脑）。
  responder,
}

/// 派生出来的三把会话密钥。
class P2pKeys {
  const P2pKeys({required this.kPunch, required this.kA2B, required this.kB2A});

  /// 打洞包的 HMAC 密钥。
  final Uint8List kPunch;

  /// 发起方 → 应答方。
  final Uint8List kA2B;

  /// 应答方 → 发起方。
  final Uint8List kB2A;

  /// 本端发数据用的密钥。
  Uint8List sendKey(P2pRole role) => role == P2pRole.initiator ? kA2B : kB2A;

  /// 本端收数据用的密钥（与 [sendKey] 相反的那把）。
  Uint8List receiveKey(P2pRole role) => role == P2pRole.initiator ? kB2A : kA2B;
}

/// HKDF 的三个 `info`（规范 §3.3）。**改这里等于改线格式**：向量会一起红。
const String p2pInfoPunch = 'dsh-mobile/p2p/v1/punch';
const String p2pInfoA2B = 'dsh-mobile/p2p/v1/a2b';
const String p2pInfoB2A = 'dsh-mobile/p2p/v1/b2a';

/// `punchKey` + `connId` → 三把密钥（HKDF-SHA256，`salt = connId`，输出 32 字节）。
///
/// 形状不对就抛 [ArgumentError]：这两个值都是我们自己在 `p2p.negotiate` 里产生的，
/// 出错说明本端装配有问题，不是对端的输入。
Future<P2pKeys> deriveP2pKeys({
  required Uint8List punchKey,
  required Uint8List connId,
}) async {
  if (punchKey.length != 32) {
    throw ArgumentError.value(punchKey.length, 'punchKey', '必须是 32 字节');
  }
  if (connId.length != 4) {
    throw ArgumentError.value(connId.length, 'connId', '必须是 4 字节');
  }
  Future<Uint8List> derive(String info) =>
      hkdf(ikm: punchKey, salt: connId, info: utf8.encode(info), length: 32);
  return P2pKeys(
    kPunch: await derive(p2pInfoPunch),
    kA2B: await derive(p2pInfoA2B),
    kB2A: await derive(p2pInfoB2A),
  );
}

/// 封包时包长超过 [maxPacketBytes]。
///
/// **必须抛而不是截断**：截断的包在对端解不开，症状会伪装成"网络丢包"。
class P2pPacketTooLargeException implements Exception {
  const P2pPacketTooLargeException(this.bytes);

  final int bytes;

  @override
  String toString() =>
      'P2pPacketTooLargeException: 包 $bytes 字节 > 上限 $maxPacketBytes'
      '（分片上限是 $fragmentPayload）';
}

/// 解不开一个包（魔数/版本/connId/认证/长度任一不对）。
///
/// 调用方（ARQ）把它当"这个包不该被接受"并静默丢弃 —— 公网 UDP 上会有人乱打。
class P2pDecryptException implements Exception {
  const P2pDecryptException(this.message);

  final String message;

  @override
  String toString() => 'P2pDecryptException: $message';
}

/// 解开的包：头 + 内层帧头 + 载荷。
class P2pOpenedPacket {
  const P2pOpenedPacket({
    required this.header,
    required this.inner,
    required this.payload,
  });

  final P2pHeader header;
  final P2pInner inner;
  final Uint8List payload;
}

/// 打洞包解析结果。
class P2pPunch {
  const P2pPunch({
    required this.flags,
    required this.connId,
    required this.pktSeq,
    required this.challenge,
    required this.tsMs,
  });

  final int flags;
  final int connId;
  final int pktSeq;
  final Uint8List challenge;
  final int tsMs;
}

final AesGcm _aesGcm = AesGcm.with256bits();
final Hmac _hmac = Hmac.sha256();

/// `nonce = connId(4) ‖ pktSeq(4) ‖ 0(4)`（规范 §3）。
Uint8List p2pNonce(int connId, int pktSeq) {
  final nonce = Uint8List(12);
  final view = ByteData.sublistView(nonce);
  view.setUint32(0, connId, Endian.big);
  view.setUint32(4, pktSeq, Endian.big);
  view.setUint32(8, 0, Endian.big);
  return nonce;
}

/// 封一个数据/控制包：`头(12) ‖ AEAD(内层 ‖ 载荷) ‖ tag(16)`，AAD 是整个 12 字节头。
///
/// 超 [maxPacketBytes] 抛 [P2pPacketTooLargeException]（见该类说明）。
Future<Uint8List> sealP2pPacket({
  required P2pHeader header,
  required P2pInner inner,
  required Uint8List payload,
  required Uint8List key,
}) async {
  final head = encodeHeader(header);
  final innerHead = encodeInner(inner);
  final plaintext = Uint8List(innerHead.length + payload.length)
    ..setRange(0, innerHead.length, innerHead)
    ..setRange(innerHead.length, innerHead.length + payload.length, payload);
  final box = await _aesGcm.encrypt(
    plaintext,
    secretKey: SecretKey(key),
    nonce: p2pNonce(header.connId, header.pktSeq),
    aad: head,
  );
  final packet = Uint8List(
    head.length + box.cipherText.length + box.mac.bytes.length,
  );
  var offset = 0;
  packet.setRange(offset, offset + head.length, head);
  offset += head.length;
  packet.setRange(offset, offset + box.cipherText.length, box.cipherText);
  offset += box.cipherText.length;
  packet.setRange(offset, offset + box.mac.bytes.length, box.mac.bytes);
  if (packet.length > maxPacketBytes) {
    throw P2pPacketTooLargeException(packet.length);
  }
  return packet;
}

/// 解一个包。**任何不合法都抛 [P2pDecryptException]**（调用方静默丢弃）。
///
/// `connId` 由调用方给出并与包头比对：这是 AAD 之外的第二道口令，
/// 挡住"另一个会话的包被串到这里"。
Future<P2pOpenedPacket> openP2pPacket({
  required Uint8List bytes,
  required int connId,
  required Uint8List key,
}) async {
  final header = decodeHeader(bytes);
  if (header == null) throw const P2pDecryptException('包头魔数或版本不对');
  if (header.connId != connId) {
    throw const P2pDecryptException('connId 不是这次会话的');
  }
  if (bytes.length < headerBytes + innerBytes + tagBytes) {
    throw const P2pDecryptException('包太短');
  }
  final actualHeader = Uint8List.sublistView(bytes, 0, headerBytes);
  final cipherText = Uint8List.sublistView(
    bytes,
    headerBytes,
    bytes.length - tagBytes,
  );
  final tag = Uint8List.sublistView(bytes, bytes.length - tagBytes);
  final List<int> plaintext;
  try {
    plaintext = await _aesGcm.decrypt(
      SecretBox(
        cipherText,
        nonce: p2pNonce(header.connId, header.pktSeq),
        mac: Mac(tag),
      ),
      secretKey: SecretKey(key),
      aad: actualHeader,
    );
  } on SecretBoxAuthenticationError {
    throw const P2pDecryptException('AEAD 认证失败');
  }
  final plain = Uint8List.fromList(plaintext);
  final inner = decodeInner(plain);
  if (inner == null) throw const P2pDecryptException('内层帧头长度不对');
  final payload = Uint8List.sublistView(plain, innerBytes);
  if (payload.length != inner.payloadLen) {
    throw P2pDecryptException(
      'payloadLen(${inner.payloadLen}) 与实到载荷(${payload.length}) 不符',
    );
  }
  return P2pOpenedPacket(header: header, inner: inner, payload: payload);
}

/// 打洞包：`头(12) ‖ challenge(8) ‖ ts(8) ‖ hmac(32)` = 60 字节（规范 §3.1）。
Future<Uint8List> encodeP2pPunch({
  required int flags,
  required int connId,
  required int pktSeq,
  required Uint8List challenge,
  required int tsMs,
  required Uint8List kPunch,
}) async {
  if (challenge.length != challengeBytes) {
    throw ArgumentError.value(challenge.length, 'challenge', '必须是 8 字节');
  }
  final header = encodeHeader(
    P2pHeader(flags: flags, connId: connId, pktSeq: pktSeq),
  );
  final body = Uint8List(challengeBytes + 8);
  body.setRange(0, challengeBytes, challenge);
  ByteData.sublistView(body).setUint64(challengeBytes, tsMs, Endian.big);
  final mac = await _punchMac(kPunch, header, body);
  final packet = Uint8List(header.length + body.length + mac.length)
    ..setRange(0, header.length, header)
    ..setRange(header.length, header.length + body.length, body)
    ..setRange(
      header.length + body.length,
      header.length + body.length + mac.length,
      mac,
    );
  return packet;
}

/// 验打洞包。**HMAC 不对就返回 `null`** —— 不对任何没认证过的包做回声。
Future<P2pPunch?> verifyP2pPunch({
  required Uint8List bytes,
  required Uint8List kPunch,
}) async {
  if (bytes.length != punchPacketBytes) return null;
  final header = decodeHeader(bytes);
  if (header == null) return null;
  if (header.flags != P2pFlags.punch && header.flags != P2pFlags.punchAck) {
    return null;
  }
  final headerSlice = Uint8List.sublistView(bytes, 0, headerBytes);
  final body = Uint8List.sublistView(
    bytes,
    headerBytes,
    headerBytes + challengeBytes + 8,
  );
  final actual = Uint8List.sublistView(bytes, headerBytes + challengeBytes + 8);
  final expected = await _punchMac(kPunch, headerSlice, body);
  if (!constantTimeEquals(expected, actual)) return null;
  return P2pPunch(
    flags: header.flags,
    connId: header.connId,
    pktSeq: header.pktSeq,
    challenge: Uint8List.fromList(body.sublist(0, challengeBytes)),
    tsMs: ByteData.sublistView(body).getUint64(challengeBytes, Endian.big),
  );
}

Future<Uint8List> _punchMac(
  Uint8List kPunch,
  Uint8List header,
  Uint8List body,
) async {
  final mac = await _hmac.calculateMac(<int>[
    ...header,
    ...body,
  ], secretKey: SecretKey(kPunch));
  return Uint8List.fromList(mac.bytes);
}

/// 定长字节的**常量时间**比较（HMAC 校验不许按提前返回）。
///
/// 长度不等本身就是公开信息（报文长度对端可见），所以先比长度不算泄漏。
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var index = 0; index < a.length; index += 1) {
    diff |= a[index] ^ b[index];
  }
  return diff == 0;
}
