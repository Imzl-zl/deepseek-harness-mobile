import assert from 'node:assert/strict'
import { test } from 'node:test'

import type { Context } from '@deepseek-ai/cordis'

import { createAttachmentsFace } from '../src/dsh/attachments.js'
import { createHandlers } from '../src/handlers.js'
import { ProtocolError } from '../src/protocol/errors.js'
import { CAPS } from './support/fixture-handlers.js'

const REF = {
  attachmentId: `sha256:${'b'.repeat(64)}`,
  mediaType: 'image/png' as const,
  bytes: 100,
  width: 1200,
  height: 800,
  name: 'shot.png',
}

function serviceContext(
  readImageRequest: (ref: unknown, target: unknown) => Promise<unknown>,
): Context {
  return {
    get(name: string) {
      return name === 'attachments' ? { readImageRequest } : undefined
    },
  } as unknown as Context
}

test('attachment.read 按档位映射宿主 readImageRequest 并回 base64', async () => {
  const calls: Array<{ ref: unknown; target: unknown }> = []
  const face = createAttachmentsFace(
    serviceContext(async (ref, target) => {
      calls.push({ ref, target })
      return {
        data: Uint8Array.of(9, 8, 7),
        mediaType: 'image/webp',
        bytes: 3,
        width: 480,
        height: 320,
      }
    }),
  )

  const thumb = await face.read(REF, 'thumb')
  assert.deepEqual(thumb, {
    mediaType: 'image/webp',
    data: Buffer.from([9, 8, 7]).toString('base64'),
    bytes: 3,
    width: 480,
    height: 320,
  })
  assert.deepEqual(calls[0]?.ref, REF)
  assert.deepEqual(calls[0]?.target, {
    width: 480,
    height: 480,
    maxImageBytes: 256 * 1024,
    imageTargetBytes: 180 * 1024,
  })

  await face.read(REF, undefined)
  assert.deepEqual(calls[1]?.target, {
    width: 1600,
    height: 1600,
    maxImageBytes: 800 * 1024,
    imageTargetBytes: 512 * 1024,
  })
})

test('attachment.read 严校验 ref / profile 形状', async () => {
  const face = createAttachmentsFace(
    serviceContext(async () => {
      throw new Error('不该调用宿主')
    }),
  )
  for (const bad of [null, 'x', { ...REF, attachmentId: '' }, { ...REF, mediaType: 'image/bmp' }, { ...REF, width: 0 }]) {
    await assert.rejects(
      () => face.read(bad, 'thumb'),
      (error: unknown) => error instanceof ProtocolError && error.code === 'session/attachment-invalid',
    )
  }
  await assert.rejects(
    () => face.read(REF, 'huge'),
    (error: unknown) => error instanceof ProtocolError && error.code === 'protocol/bad-frame',
  )
})

test('宿主附件错误抬成 session/attachment-invalid，未知错误不伪装', async () => {
  const mapped = createAttachmentsFace(
    serviceContext(async () => {
      throw Object.assign(new Error('missing'), { code: 'ATTACHMENT_NOT_FOUND' })
    }),
  )
  await assert.rejects(
    () => mapped.read(REF, 'thumb'),
    (error: unknown) =>
      error instanceof ProtocolError &&
      error.code === 'session/attachment-invalid' &&
      error.message.includes('missing'),
  )

  const unexpected = createAttachmentsFace(
    serviceContext(async () => {
      throw new Error('boom')
    }),
  )
  await assert.rejects(
    () => unexpected.read(REF, 'thumb'),
    /boom/,
  )
})

test('createHandlers 挂 attachment.read 并回 {image} 信封', async () => {
  const handlers = createHandlers({
    caps: () => ({ ...CAPS }),
    aliasVersion: () => 0,
    devices: () => [],
    sessions: {} as never,
    aliases: { ensure: async () => 'sid', sessionOf: () => undefined },
    attachments: {
      read: async () => ({
        mediaType: 'image/webp',
        data: 'AQID',
        bytes: 3,
        width: 16,
        height: 16,
      }),
    },
  })
  const handler = handlers['attachment.read']
  assert.ok(handler !== undefined)
  const result = await handler({ attachment: REF, profile: 'thumb' }, {})
  assert.deepEqual(result, {
    image: { mediaType: 'image/webp', data: 'AQID', bytes: 3, width: 16, height: 16 },
  })
})
