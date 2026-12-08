/// 跨端 P2P 向量的逐字节回放：`protocol/p2p-vectors.json`。
///
/// ## 这个数从哪来
///
/// **42 项断言**，与 `protocol/verify-p2p-vectors.mjs` 打印的计数一字不差。
/// 约定与 `connector/tests/vectors.test.ts`（对着 `verify-vectors.mjs` 的 49 项）
/// 是同一个：两侧实现跑同一批向量，**断言数对不上说明移植时漏了断言** ——
/// 而漏掉的那一条，往往正是"某一侧悄悄算错"的那一条。
///
/// | 组 | 项数 |
/// |---|---|
/// | 密钥派生 3 + 三把互不相同 1 | 4 |
/// | 包头 编 / 解 / 坏魔数 | 3 |
/// | 内层帧头 编 / 解 | 2 |
/// | 五种包 × (bytes / open / payload / inner) | 20 |
/// | 打洞 请求 bytes / verify / ack bytes / ack verify / 别的密钥验不过 | 5 |
/// | STUN 请求 bytes 1 + 四条应答解析 4 | 5 |
/// | 篡改 3 | 3 |
/// | 合计 | **42** |
///
/// ## 样本从哪来
///
/// 由**参考实现**（`protocol/tools/p2p-core.mjs`，只用 `node:crypto`）生成、由
/// `protocol/verify-p2p-vectors.mjs` 用同一个实现重算守住。所以这里不是在
/// "复述我们自己的假设"：它是独立于手机侧与电脑侧实现的第三方结果。
///
/// ## 失败的判读方向
///
/// 这个文件红了，通常意味着**行格式变了**（包布局、密钥 `info`、nonce、AAD 之一）。
/// 正确的处置是：确认改动是有意的 ⇒ 参考侧重新生成向量 ⇒ 两侧实现同步。
/// **不要**只改这里让它变绿 —— 那等于把"跨端逐字节一致"换成"自己和自己一致"。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_mobile/core/p2p/p2p_crypto.dart';
import 'package:dsh_mobile/core/p2p/p2p_packet.dart';
import 'package:dsh_mobile/core/p2p/stun_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// 向量相对 `app/`（`flutter test` 的工作目录）的路径。
///
/// 与 `app/test/wire_shapes_replay_test.dart` 找
/// `../connector/tests/fixtures/wire-shapes.json` 是同一个办法：
/// `flutter test` 的工作目录就是 `app/`，所以仓库根在 `..`。
const String kP2pVectorsPath = '../protocol/p2p-vectors.json';

/// `protocol/verify-p2p-vectors.mjs` 的断言总数。**只能因为参考侧变了才改。**
const int referenceCheckCount = 42;

String get _missingFileHint =>
    '向量文件不存在：$kP2pVectorsPath\n'
    '这一条**不许 skip**：跳过等于让整套逐字节门禁静默退化成空跑。'
    '重新生成：node protocol/tools/gen-p2p-vectors.mjs';

Map<String, Object?> _loadVectors() {
  final file = File(kP2pVectorsPath);
  if (!file.existsSync()) fail(_missingFileHint);
  final decoded = jsonDecode(file.readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    fail('向量顶层不是对象：$kP2pVectorsPath');
  }
  return decoded;
}

void main() {
  test(
    'P2P 向量：派生 + 包头 + 内层 + 五种包 + 打洞 + STUN + 篡改，$referenceCheckCount 项',
    () async {
      final vectors = _loadVectors();
      final failures = <String>[];
      var checks = 0;

      void check(bool ok, String label, [String? detail]) {
        checks += 1;
        if (!ok) failures.add(detail == null ? label : '$label → $detail');
      }

      // ---- 1. 密钥派生 ----
      final derivation = _map(vectors['derivation']);
      final input = _map(derivation['input']);
      final connIdHex = _string(input['connId']);
      final connId = int.parse(connIdHex, radix: 16);
      final keys = await deriveP2pKeys(
        punchKey: _hex(_string(input['punchKeyHex'])),
        connId: _hex(connIdHex),
      );
      final keyHex = <String, String>{
        'kPunch': _toHex(keys.kPunch),
        'kA2B': _toHex(keys.kA2B),
        'kB2A': _toHex(keys.kB2A),
      };
      final expectedKeys = _map(derivation['expected']);
      for (final name in keyHex.keys) {
        final want = _string(expectedKeys[name]);
        check(
          keyHex[name] == want,
          'derivation.$name',
          '向量 $want，重算 ${keyHex[name]}',
        );
      }
      check(
        keyHex['kPunch'] != keyHex['kA2B'] &&
            keyHex['kA2B'] != keyHex['kB2A'] &&
            keyHex['kPunch'] != keyHex['kB2A'],
        '三把密钥必须互不相同（同一把 punchKey 派生，靠 info 分开）',
      );

      // ---- 2. 包头 ----
      final headerVector = _map(vectors['header']);
      final headerFields = _map(headerVector['fields']);
      final header = encodeHeader(
        P2pHeader(
          flags: _int(headerFields['flags']),
          connId: int.parse(_string(headerFields['connId']), radix: 16),
          pktSeq: _int(headerFields['pktSeq']),
        ),
      );
      check(
        _toHex(header) == _string(headerVector['bytes']),
        'header.bytes',
        '向量 ${_string(headerVector['bytes'])}，重算 ${_toHex(header)}',
      );
      final decodedHeader = decodeHeader(header);
      check(
        decodedHeader != null &&
            decodedHeader.pktSeq == _int(headerFields['pktSeq']) &&
            decodedHeader.connId == connId &&
            decodedHeader.flags == _int(headerFields['flags']),
        'header.解码往返',
      );
      final wrongMagic = Uint8List.fromList(header)
        ..[0] = 0x44
        ..[1] = 0x51;
      check(decodeHeader(wrongMagic) == null, 'header.魔数不对必须丢');

      // ---- 3. 内层帧头 ----
      final innerVector = _map(vectors['inner']);
      final innerFields = _map(innerVector['fields']);
      final inner = encodeInner(_innerOf(innerFields));
      check(
        _toHex(inner) == _string(innerVector['bytes']),
        'inner.bytes',
        '向量 ${_string(innerVector['bytes'])}，重算 ${_toHex(inner)}',
      );
      final decodedInner = decodeInner(inner);
      check(
        decodedInner != null &&
            decodedInner.streamSeq == _int(innerFields['streamSeq']) &&
            decodedInner.sackMask == _int(innerFields['sackMask']) &&
            decodedInner.fragFlag == _int(innerFields['fragFlag']),
        'inner.解码往返',
      );

      // ---- 4. 五种包：封出来的字节 + 解得开 + 载荷与内层一致 ----
      final packets = <Map<String, Object?>>[
        for (final raw in _list(vectors['packets'])) _map(raw),
      ];
      for (final packet in packets) {
        final id = _string(packet['id']);
        final innerOfPacket = _map(packet['inner']);
        final bytes = await sealP2pPacket(
          header: P2pHeader(
            flags: _int(packet['flags']),
            connId: connId,
            pktSeq: _int(packet['pktSeq']),
          ),
          inner: _innerOf(innerOfPacket),
          payload: _hex(_string(packet['payloadHex'])),
          key: keys.kA2B,
        );
        check(
          _toHex(bytes) == _string(packet['bytes']),
          '$id.bytes',
          '向量 ${_string(packet['bytes'])}，重算 ${_toHex(bytes)}',
        );
        P2pOpenedPacket opened;
        try {
          opened = await openP2pPacket(
            bytes: bytes,
            connId: connId,
            key: keys.kA2B,
          );
          check(true, '$id.open');
        } on P2pDecryptException catch (error) {
          check(false, '$id.open', '$error');
          continue;
        }
        check(
          _toHex(opened.payload) == _string(packet['payloadHex']),
          '$id.payload',
          '向量 ${_string(packet['payloadHex'])}，解出 ${_toHex(opened.payload)}',
        );
        check(
          opened.inner.fragFlag == _int(innerOfPacket['fragFlag']) &&
              opened.inner.recvWin == _int(innerOfPacket['recvWin']),
          '$id.inner',
        );
      }

      // ---- 5. 打洞包（明文 + HMAC）----
      final punch = _map(vectors['punch']);
      final punchRequest = _map(punch['request']);
      final punchRequestBytes = await encodeP2pPunch(
        flags: _int(punchRequest['flags']),
        connId: int.parse(_string(punchRequest['connId']), radix: 16),
        pktSeq: _int(punchRequest['pktSeq']),
        challenge: _hex(_string(punchRequest['challengeHex'])),
        tsMs: _int(punchRequest['tsMs']),
        kPunch: keys.kPunch,
      );
      check(
        _toHex(punchRequestBytes) == _string(punchRequest['bytes']),
        'punch.request.bytes',
        '重算 ${_toHex(punchRequestBytes)}',
      );
      final verified = await verifyP2pPunch(
        bytes: punchRequestBytes,
        kPunch: keys.kPunch,
      );
      check(
        verified != null &&
            _toHex(verified.challenge) ==
                _string(punchRequest['challengeHex']) &&
            verified.flags == P2pFlags.punch,
        'punch.verify',
      );
      final punchAck = _map(punch['ack']);
      final punchAckBytes = await encodeP2pPunch(
        flags: _int(punchAck['flags']),
        connId: int.parse(_string(punchAck['connId']), radix: 16),
        pktSeq: _int(punchAck['pktSeq']),
        challenge: _hex(_string(punchAck['challengeHex'])),
        tsMs: _int(punchAck['tsMs']),
        kPunch: keys.kPunch,
      );
      check(
        _toHex(punchAckBytes) == _string(punchAck['bytes']),
        'punch.ack.bytes',
        '重算 ${_toHex(punchAckBytes)}',
      );
      final ackVerified = await verifyP2pPunch(
        bytes: punchAckBytes,
        kPunch: keys.kPunch,
      );
      check(ackVerified?.flags == P2pFlags.punchAck, 'punch.ack.verify');
      check(
        await verifyP2pPunch(bytes: punchAckBytes, kPunch: keys.kB2A) == null,
        'punch.别的密钥必须验不过',
      );

      // ---- 6. STUN ----
      final stun = _map(vectors['stun']);
      final stunRequest = _map(stun['request']);
      final stunRequestBytes = encodeBindingRequest(
        _hex(_string(stunRequest['transactionId'])),
      );
      check(
        _toHex(stunRequestBytes) == _string(stunRequest['bytes']),
        'stun.request.bytes',
        '重算 ${_toHex(stunRequestBytes)}',
      );
      for (final raw in _list(stun['responses'])) {
        final response = _map(raw);
        final parsed = parseXorMappedV4(_hex(_string(response['bytes'])));
        final expect = response['expect'];
        final ok = expect == null
            ? parsed == null
            : parsed != null &&
                  parsed.ip == _string(_map(expect)['ip']) &&
                  parsed.port == _int(_map(expect)['port']);
        check(
          ok,
          'stun.${_string(response['id'])}',
          '期望 ${jsonEncode(expect)}，解出 ${jsonEncode(parsed == null ? null : {'ip': parsed.ip, 'port': parsed.port})}',
        );
      }

      // ---- 7. 篡改：三条都必须解不开 ----
      final keyByName = <String, Uint8List>{
        'kPunch': keys.kPunch,
        'kA2B': keys.kA2B,
        'kB2A': keys.kB2A,
      };
      for (final raw in _list(vectors['tamper'])) {
        final tamperCase = _map(raw);
        final packetId = _string(tamperCase['packetId']);
        final packet = packets.where((entry) => entry['id'] == packetId);
        if (packet.isEmpty) {
          check(false, _string(tamperCase['id']), '向量里没有 $packetId');
          continue;
        }
        var bytes = _hex(_string(packet.first['bytes']));
        final trim = tamperCase['trimBytes'];
        if (trim is int) {
          bytes = Uint8List.sublistView(bytes, 0, bytes.length - trim);
        }
        var threw = false;
        try {
          await openP2pPacket(
            bytes: bytes,
            connId: int.parse(_string(tamperCase['connId']), radix: 16),
            key: keyByName[_string(tamperCase['key'])]!,
          );
        } on P2pDecryptException {
          threw = true;
        }
        check(threw, _string(tamperCase['id']), tamperCase['note'] as String?);
      }

      expect(
        failures,
        isEmpty,
        reason:
            '与 protocol/verify-p2p-vectors.mjs 不一致的断言：\n${failures.join('\n')}',
      );
      expect(
        checks,
        referenceCheckCount,
        reason:
            '断言数期望 $referenceCheckCount（参考侧），实际 $checks：'
            '数量对不上说明移植时漏了断言',
      );
    },
  );
}

Map<String, Object?> _map(Object? value) {
  if (value is! Map) fail('向量里的 $value 不是对象');
  return value.cast<String, Object?>();
}

List<Object?> _list(Object? value) {
  if (value is! List) fail('向量里的 $value 不是数组');
  return value.cast<Object?>();
}

String _string(Object? value) {
  if (value is! String) fail('向量里的 $value 不是字符串');
  return value;
}

int _int(Object? value) {
  if (value is! int) fail('向量里的 $value 不是整数');
  return value;
}

Uint8List _hex(String text) {
  final out = Uint8List(text.length ~/ 2);
  for (var index = 0; index < out.length; index += 1) {
    out[index] = int.parse(text.substring(index * 2, index * 2 + 2), radix: 16);
  }
  return out;
}

String _toHex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

P2pInner _innerOf(Map<String, Object?> fields) => P2pInner(
  streamSeq: _int(fields['streamSeq']),
  ackSeq: _int(fields['ackSeq']),
  sackMask: _int(fields['sackMask']),
  recvWin: _int(fields['recvWin']),
  fragFlag: _int(fields['fragFlag']),
  payloadLen: _int(fields['payloadLen']),
);
