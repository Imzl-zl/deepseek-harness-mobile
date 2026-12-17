/**
 * 会话图片附件读取面（`attachment.read`，只读）。
 *
 * 宿主的 `ctx.attachments`（`LocalAttachmentStore`）自带确定性缩放 + WebP/JPEG 压缩阶梯 +
 * 磁盘缓存（`packages/attachment/attachment-local/src/request-image.ts:221-253`），并会校验
 * `attachmentId` 摘要与媒体类型。所以连接器**不引 sharp、不重写压缩**：
 *
 * 1. 严格校验事件里的 `ImageAttachmentRef` 形状（`packages/attachment/attachment/src/types.ts:11-32`）；
 * 2. 按手机显示档位映射成宿主的 `readImageRequest` target（`attachment/src/index.ts:277-289`）；
 * 3. 把压好的字节编成规范 base64 过线（`thumb` / `preview` 两档都远低于单帧 8 MiB）。
 *
 * 失败码：宿主 `AttachmentError` 的封闭码（`attachment/src/error.ts:20-31`）统一抬成
 * `session/attachment-invalid`（封闭表内，客户端动作 `disable-and-annotate`：附件坏了不重试）。
 *
 * Note: 取舍见 `.agents/notes/implemented/2026-12-17-image-and-html-preview.md`。
 */
import type { Context } from '@deepseek-ai/cordis'

import { ProtocolError } from '../protocol/errors.js'

/** 手机显示档位（`thumb` = 消息气泡/工具卡缩略图；`preview` = 全屏查看）。 */
export type ImageProfile = 'thumb' | 'preview'

/** 事件内容块里的图片引用（`packages/attachment/attachment/src/types.ts:11-32`）。 */
export interface ImageAttachmentRef {
  attachmentId: string
  mediaType: 'image/png' | 'image/jpeg' | 'image/webp' | 'image/gif'
  bytes: number
  width: number
  height: number
  name?: string
  originalDimensions?: { width: number; height: number }
}

/** 给手机的压缩后图片（`data` 是规范 base64，无换行）。 */
export interface AttachmentImage {
  mediaType: string
  data: string
  bytes: number
  width: number
  height: number
}

export interface AttachmentsFace {
  read(attachment: unknown, profile: unknown): Promise<AttachmentImage>
}

interface RequestTarget {
  width: number
  height: number
  maxImageBytes: number
  imageTargetBytes: number
}

interface AttachmentService {
  readImageRequest(
    ref: ImageAttachmentRef,
    target: RequestTarget,
    signal?: AbortSignal,
  ): Promise<{
    data: Uint8Array
    mediaType: string
    bytes: number
    width: number
    height: number
  }>
}

/**
 * 两档显示目标（长边像素 / 压缩目标字节）。`readImageRequest` 保证不放大，
 * 小于目标且字节够小的原图（如小 GIF / 透明 PNG）原样返回。
 */
const PROFILES: Record<ImageProfile, RequestTarget> = {
  thumb: {
    width: 480,
    height: 480,
    maxImageBytes: 256 * 1024,
    imageTargetBytes: 180 * 1024,
  },
  preview: {
    width: 1600,
    height: 1600,
    maxImageBytes: 800 * 1024,
    imageTargetBytes: 512 * 1024,
  },
}

const MEDIA_TYPES = new Set([
  'image/png',
  'image/jpeg',
  'image/webp',
  'image/gif',
])

/** 宿主附件错误码表（`attachment/src/error.ts:20-31`）。 */
const ATTACHMENT_ERROR_CODES = new Set([
  'TOO_MANY_IMAGES',
  'IMAGES_TOO_LARGE',
  'UNSUPPORTED_IMAGE_TYPE',
  'INVALID_IMAGE_BASE64',
  'INVALID_IMAGE',
  'IMAGE_TYPE_MISMATCH',
  'IMAGE_TOO_LARGE',
  'IMAGE_TOO_MANY_PIXELS',
  'IMAGE_DIMENSION_TOO_LARGE',
  'INVALID_FILE_BASE64',
  'INVALID_ATTACHMENT_REF',
  'ATTACHMENT_CORRUPT',
  'ATTACHMENT_WRITE_FAILED',
  'ATTACHMENT_NOT_FOUND',
  'ATTACHMENT_READ_FAILED',
  'ATTACHMENT_PROJECTION_UNSUPPORTED',
  'IMAGE_REQUEST_TOO_LARGE',
  'ATTACHMENT_FILES_UNSUPPORTED',
])

function positiveInt(value: unknown): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value) && value > 0
}

function invalid(message: string): ProtocolError {
  return new ProtocolError('session/attachment-invalid', message)
}

/** 校验并逐字段重建引用：不 spread，未来宿主新字段不悄悄过线。 */
function parseRef(raw: unknown): ImageAttachmentRef {
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) {
    throw invalid('attachment 必须是对象')
  }
  const row = raw as Record<string, unknown>
  const attachmentId = row['attachmentId']
  const mediaType = row['mediaType']
  const bytes = row['bytes']
  const width = row['width']
  const height = row['height']
  if (typeof attachmentId !== 'string' || attachmentId === '' || attachmentId.length > 256) {
    throw invalid('attachment.attachmentId 不是有效字符串')
  }
  if (typeof mediaType !== 'string' || !MEDIA_TYPES.has(mediaType)) {
    throw invalid('attachment.mediaType 不在 png/jpeg/webp/gif 之内')
  }
  if (!positiveInt(bytes) || !positiveInt(width) || !positiveInt(height)) {
    throw invalid('attachment 的 bytes / width / height 必须是正整数')
  }
  const name = row['name']
  if (name !== undefined && typeof name !== 'string') {
    throw invalid('attachment.name 必须是字符串')
  }
  let originalDimensions: ImageAttachmentRef['originalDimensions']
  const rawDims = row['originalDimensions']
  if (rawDims !== undefined) {
    if (typeof rawDims !== 'object' || rawDims === null || Array.isArray(rawDims)) {
      throw invalid('attachment.originalDimensions 必须是对象')
    }
    const dims = rawDims as Record<string, unknown>
    if (!positiveInt(dims['width']) || !positiveInt(dims['height'])) {
      throw invalid('attachment.originalDimensions 的宽高必须是正整数')
    }
    originalDimensions = { width: dims['width'], height: dims['height'] }
  }
  return {
    attachmentId,
    mediaType: mediaType as ImageAttachmentRef['mediaType'],
    bytes,
    width,
    height,
    ...(name === undefined ? {} : { name }),
    ...(originalDimensions === undefined ? {} : { originalDimensions }),
  }
}

function parseProfile(raw: unknown): ImageProfile {
  if (raw === undefined) return 'preview'
  if (raw === 'thumb' || raw === 'preview') return raw
  throw new ProtocolError('protocol/bad-frame', 'profile 必须是 thumb 或 preview')
}

export function createAttachmentsFace(ctx: Context): AttachmentsFace {
  const serviceOf = (): AttachmentService => {
    const service = ctx.get('attachments') as AttachmentService | undefined
    if (service === undefined) {
      throw new ProtocolError('internal', 'attachments 服务不在：图片附件面不可用')
    }
    return service
  }

  return {
    read: async (attachment, profile) => {
      const ref = parseRef(attachment)
      const target = PROFILES[parseProfile(profile)]
      try {
        const image = await serviceOf().readImageRequest(ref, target)
        return {
          mediaType: image.mediaType,
          data: Buffer.from(image.data).toString('base64'),
          bytes: image.bytes,
          width: image.width,
          height: image.height,
        }
      } catch (error) {
        const code = (error as { code?: unknown } | null)?.code
        if (typeof code === 'string' && ATTACHMENT_ERROR_CODES.has(code)) {
          throw invalid(error instanceof Error ? error.message : String(error))
        }
        throw error
      }
    },
  }
}
