import { supabase } from '../supabase'

const workerUrl = import.meta.env.VITE_R2_WORKER_URL?.replace(/\/$/, '')
export async function photoRequest(kind, id, method, file) {
  if (!workerUrl) throw new Error('The document Worker URL is not configured.')
  const { data: { session } } = await supabase.auth.getSession()
  if (!session) throw new Error('Your session expired. Sign in again.')
  const body = file ? new FormData() : undefined
  if (body) body.append('file', file)
  const response = await fetch(`${workerUrl}/${kind}/${id}/photo`, { method, headers: { Authorization: `Bearer ${session.access_token}` }, body })
  if (!response.ok) throw new Error((await response.json().catch(() => ({}))).error || 'Profile photo request failed.')
  return response
}

