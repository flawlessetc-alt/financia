import { useQuery } from '@tanstack/react-query'
import { householdKeys, useMembership } from '@/app/household'
import { AppError, toAppError } from '@/lib/errors'
import { supabase } from '@/lib/supabase'

// ---------------------------------------------------------------------
// Comprobantes (D.6): bucket privado, 5 MB, JPG/PNG/WEBP/HEIC/PDF.
// Las fotos se reducen en el celular antes de subirlas.
// ---------------------------------------------------------------------

export const BUCKET = 'attachments'
export const MAX_BYTES = 5 * 1024 * 1024
/** Foto más grande que esto (o de más de 2000 px) se reduce antes de subir. */
const COMPRESS_OVER_BYTES = 1.5 * 1024 * 1024
const MAX_SIDE = 2000

export interface Attachment {
  id: string
  transaction_id: string
  storage_path: string
  file_name: string
  mime_type: string
  size_bytes: number
  uploaded_by: string
  created_at: string
  version: number
}

export const attachmentKeys = {
  list: (h: string, txId: string) => [...householdKeys.all(h), 'attachments', txId] as const,
}

export function useAttachments(transactionId: string) {
  const { householdId } = useMembership()
  return useQuery({
    queryKey: attachmentKeys.list(householdId, transactionId),
    queryFn: async () => {
      const { data, error } = await supabase.from('attachments')
        .select('id, transaction_id, storage_path, file_name, mime_type, size_bytes, uploaded_by, created_at, version')
        .eq('household_id', householdId).eq('transaction_id', transactionId).is('removed_at', null)
        .order('created_at')
      if (error) throw toAppError(error)
      return data as Attachment[]
    },
  })
}

const EXT_BY_MIME: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
  'image/heic': 'heic',
  'image/heif': 'heic',
  'application/pdf': 'pdf',
}

/** Tipo del archivo; algunos celulares no informan HEIC, se deduce por extensión. */
export function mimeOf(file: File): string | null {
  if (file.type && EXT_BY_MIME[file.type]) return file.type
  const ext = file.name.toLowerCase().split('.').pop()
  if (ext === 'heic' || ext === 'heif') return 'image/heic'
  if (ext === 'pdf') return 'application/pdf'
  if (ext === 'jpg' || ext === 'jpeg') return 'image/jpeg'
  return null
}

async function compressImage(file: File, mime: string): Promise<Blob | null> {
  if (!['image/jpeg', 'image/png', 'image/webp'].includes(mime)) return null
  if (typeof createImageBitmap !== 'function') return null
  try {
    const bitmap = await createImageBitmap(file)
    const scale = Math.min(1, MAX_SIDE / Math.max(bitmap.width, bitmap.height))
    if (scale === 1 && file.size <= COMPRESS_OVER_BYTES) return null
    const canvas = document.createElement('canvas')
    canvas.width = Math.round(bitmap.width * scale)
    canvas.height = Math.round(bitmap.height * scale)
    canvas.getContext('2d')?.drawImage(bitmap, 0, 0, canvas.width, canvas.height)
    bitmap.close()
    const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.82))
    return blob && blob.size < file.size ? blob : null
  } catch {
    return null
  }
}

export interface PreparedFile {
  blob: Blob
  mime: string
  ext: string
  name: string
  sha256: string
}

/** Valida, reduce (si es foto grande) y calcula la huella SHA-256. */
export async function prepareFile(file: File): Promise<PreparedFile> {
  const mime = mimeOf(file)
  if (!mime) throw new AppError('invalid_file_type', 'Solo fotos (JPG, PNG, WEBP, HEIC) o PDF.')
  const compressed = await compressImage(file, mime)
  const blob: Blob = compressed ?? file
  const finalMime = compressed ? 'image/jpeg' : mime
  if (blob.size > MAX_BYTES) throw new AppError('file_too_large', 'El archivo pesa más de 5 MB. Toma la foto con menos resolución o reduce el PDF.')
  const digest = await crypto.subtle.digest('SHA-256', await blob.arrayBuffer())
  const sha256 = [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('')
  const ext = EXT_BY_MIME[finalMime]!
  const base = file.name.replace(/\.[^.]+$/, '') || 'comprobante'
  return { blob, mime: finalMime, ext, name: `${base}.${ext}`.slice(0, 200), sha256 }
}

/** Sube el archivo a una ruta nueva; un reintento de la misma ruta cuenta como éxito (I.4). */
export async function uploadFile(householdId: string, prepared: PreparedFile): Promise<string> {
  const path = `${householdId}/transactions/${crypto.randomUUID()}.${prepared.ext}`
  for (let attempt = 0; attempt < 3; attempt++) {
    const { error } = await supabase.storage.from(BUCKET).upload(path, prepared.blob, { contentType: prepared.mime, upsert: false })
    if (!error) return path
    const message = (error as { message?: string }).message ?? ''
    if (/duplicate|already exists/i.test(message)) return path
    const appError = toAppError(error)
    if (appError.code !== 'network' || attempt === 2) throw appError
    await new Promise((resolve) => setTimeout(resolve, 800 * 2 ** attempt))
  }
  return path
}

/** Enlace firmado de 10 minutos para ver o descargar un comprobante. */
export async function signedUrl(path: string, download?: string): Promise<string> {
  const { data, error } = await supabase.storage.from(BUCKET).createSignedUrl(path, 600, download ? { download } : undefined)
  if (error || !data) throw toAppError(error ?? new Error('sin enlace'))
  return data.signedUrl
}

export function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${Math.round(bytes / 1024)} KB`
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
}
