const MAX_DOCUMENT_SIZE = 10 * 1024 * 1024
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i

function json(body, status, origin) {
  return new Response(JSON.stringify(body), {
    status,
    headers: corsHeaders(origin, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' }),
  })
}

function corsHeaders(origin, extra = {}) {
  return {
    'Access-Control-Allow-Origin': origin,
    'Access-Control-Allow-Methods': 'GET, POST, DELETE, OPTIONS',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type',
    'Access-Control-Max-Age': '86400',
    'Vary': 'Origin',
    ...extra,
  }
}

async function authenticatedUser(request, env) {
  const authorization = request.headers.get('Authorization')
  if (!authorization?.startsWith('Bearer ')) return null
  const response = await fetch(`${env.SUPABASE_URL}/auth/v1/user`, {
    headers: { apikey: env.SUPABASE_PUBLISHABLE_KEY, Authorization: authorization },
  })
  return response.ok ? response.json() : null
}

async function supabaseRequest(path, env, authorization, init = {}) {
  return fetch(`${env.SUPABASE_URL}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: env.SUPABASE_PUBLISHABLE_KEY,
      Authorization: authorization,
      'Content-Type': 'application/json',
      ...init.headers,
    },
  })
}

const PROJECT_FILE_TYPES = new Set([
  'application/pdf', 'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'text/plain',
])

async function projectDocumentRequest(request, env, origin, projectId, documentId) {
  if (!UUID_RE.test(projectId) || (documentId && !UUID_RE.test(documentId))) return json({ error: 'Not found' }, 404, origin)
  if (documentId ? !['GET', 'DELETE'].includes(request.method) : request.method !== 'POST') return json({ error: 'Method not allowed' }, 405, origin)
  const user = await authenticatedUser(request, env)
  if (!user?.id) return json({ error: 'Sign in required' }, 401, origin)
  const authorization = request.headers.get('Authorization')
  const projectResponse = await supabaseRequest(`projects?id=eq.${projectId}&select=id&limit=1`, env, authorization)
  if (!projectResponse.ok) return json({ error: 'Could not verify project access' }, 502, origin)
  if (!(await projectResponse.json()).length) return json({ error: 'Project not found' }, 404, origin)

  if (request.method === 'POST') {
    const declaredLength = Number(request.headers.get('Content-Length') || 0)
    if (declaredLength > MAX_DOCUMENT_SIZE + 32 * 1024) return json({ error: 'File must be 10 MB or smaller' }, 413, origin)
    const form = await request.formData()
    const file = form.get('file')
    const expenseId = form.get('expense_id')
    if (expenseId && (typeof expenseId !== 'string' || !UUID_RE.test(expenseId))) return json({ error: 'Invalid expense' }, 400, origin)
    if (expenseId) {
      const expenseResponse = await supabaseRequest(`project_expenses?id=eq.${expenseId}&project_id=eq.${projectId}&select=id&limit=1`, env, authorization)
      if (!expenseResponse.ok || !(await expenseResponse.json()).length) return json({ error: 'Expense not found' }, 404, origin)
    }
    if (!(file instanceof File) || !file.size || file.size > MAX_DOCUMENT_SIZE) return json({ error: 'Choose a file of 10 MB or less' }, 400, origin)
    const contentType = file.type.toLowerCase()
    if (!PROJECT_FILE_TYPES.has(contentType) && !/^image\/[a-z0-9.+-]+$/.test(contentType)) return json({ error: 'Unsupported document type' }, 415, origin)
    if (contentType === 'application/pdf' && new TextDecoder().decode(await file.slice(0, 5).arrayBuffer()) !== '%PDF-') return json({ error: 'Invalid PDF file' }, 415, origin)
    const fileName = file.name.replace(/[\r\n/\\]/g, '_').slice(0, 180) || 'document'
    const key = `projects/${projectId}/${crypto.randomUUID()}`
    const saved = await env.NIC_DOCUMENTS.put(key, file, { httpMetadata: { contentType }, customMetadata: { projectId, uploadedBy: user.id } })
    if (!saved) return json({ error: 'Document storage failed' }, 502, origin)
    const insert = await supabaseRequest('project_documents?select=id', env, authorization, {
      method: 'POST', headers: { Prefer: 'return=representation' },
      body: JSON.stringify({ project_id: projectId, expense_id: expenseId || null, file_name: fileName, content_type: contentType, r2_key: key }),
    })
    if (!insert.ok) {
      await env.NIC_DOCUMENTS.delete(key)
      return json({ error: 'Document could not be linked to this project' }, 502, origin)
    }
    return json({ id: (await insert.json())[0].id }, 201, origin)
  }

  const documentResponse = await supabaseRequest(`project_documents?id=eq.${documentId}&project_id=eq.${projectId}&select=file_name,content_type,r2_key&limit=1`, env, authorization)
  if (!documentResponse.ok) return json({ error: 'Could not verify document access' }, 502, origin)
  const [document] = await documentResponse.json()
  if (!document) return json({ error: 'Document not found' }, 404, origin)
  if (request.method === 'DELETE') {
    const deleted = await supabaseRequest(`project_documents?id=eq.${documentId}&project_id=eq.${projectId}&select=id`, env, authorization, { method: 'DELETE', headers: { Prefer: 'return=representation' } })
    if (!deleted.ok || !(await deleted.json()).length) return json({ error: 'Could not delete document record' }, 502, origin)
    await env.NIC_DOCUMENTS.delete(document.r2_key)
    return json({ deleted: true }, 200, origin)
  }
  const object = await env.NIC_DOCUMENTS.get(document.r2_key)
  if (!object) return json({ error: 'Document file not found' }, 404, origin)
  const safeName = document.file_name.replace(/[^a-z0-9._ -]/gi, '_').replace(/["\r\n]/g, '_')
  return new Response(object.body, { headers: corsHeaders(origin, {
    'Content-Type': document.content_type,
    'Content-Disposition': `attachment; filename="${safeName}"`,
    'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff',
  }) })
}

export default {
  async fetch(request, env) {
    const origin = request.headers.get('Origin')
    const allowedOrigins = (env.APP_ORIGINS || '').split(',').map((value) => value.trim())
    if (!origin || !allowedOrigins.includes(origin)) return new Response('Forbidden origin', { status: 403 })
    if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: corsHeaders(origin) })

    const path = new URL(request.url).pathname
    const projectMatch = path.match(/^\/projects\/([0-9a-f-]+)\/documents(?:\/([0-9a-f-]+))?$/i)
    if (projectMatch) {
      try { return await projectDocumentRequest(request, env, origin, projectMatch[1], projectMatch[2]) }
      catch (error) { console.error('Project document request failed', error); return json({ error: 'The document service encountered an error' }, 500, origin) }
    }
    const match = path.match(/^\/(investors|muzaribs|partners|facilitators)\/([0-9a-f-]+)\/(nic|photo)$/i)
    if (!match || !UUID_RE.test(match[2])) return json({ error: 'Not found' }, 404, origin)
    if (!['GET', 'POST', 'DELETE'].includes(request.method)) return json({ error: 'Method not allowed' }, 405, origin)

    const photo = match[3] === 'photo'
    if (photo && match[1] === 'facilitators') return json({ error: 'Not found' }, 404, origin)
    const field = photo ? 'photo_r2_key' : 'nic_r2_key'
    try {
      const user = await authenticatedUser(request, env)
      if (!user?.id) return json({ error: 'Sign in required' }, 401, origin)

      const investorId = match[2]
      const collection = match[1]
      const authorization = request.headers.get('Authorization')
      const investorQuery = `${collection}?id=eq.${investorId}&select=id,${field}&limit=1`
      const investorResponse = await supabaseRequest(investorQuery, env, authorization)
      if (!investorResponse.ok) return json({ error: 'Could not verify investor access' }, 502, origin)
      const [investor] = await investorResponse.json()
      if (!investor) return json({ error: 'Investor not found' }, 404, origin)

      if (request.method === 'POST') {
        if (!photo && investor[field]) return json({ error: 'This investor already has a NID document' }, 409, origin)
        const declaredLength = Number(request.headers.get('Content-Length') || 0)
        if (declaredLength > MAX_DOCUMENT_SIZE + 32 * 1024) return json({ error: 'File must be 10 MB or smaller' }, 413, origin)
        const form = await request.formData()
        const file = form.get('file')
        if (!(file instanceof File) || file.size === 0) return json({ error: 'Choose a PDF or image file' }, 400, origin)
        if (file.size > MAX_DOCUMENT_SIZE) return json({ error: 'File must be 10 MB or smaller' }, 413, origin)
        const contentType = file.type.toLowerCase()
        if (contentType !== 'application/pdf' && !/^image\/[a-z0-9.+-]+$/.test(contentType)) return json({ error: 'Only PDF and image files are supported' }, 415, origin)
        if (photo && !['image/jpeg', 'image/png', 'image/webp'].includes(contentType)) return json({ error: 'Choose a JPEG, PNG, or WebP photo' }, 415, origin)
        if (photo && file.size > 5 * 1024 * 1024) return json({ error: 'Photo must be 5 MB or smaller' }, 413, origin)
        const signature = new Uint8Array(await file.slice(0, 12).arrayBuffer())
        if (photo && !(contentType === 'image/jpeg' && signature[0] === 255 && signature[1] === 216 && signature[2] === 255 || contentType === 'image/png' && [137,80,78,71,13,10,26,10].every((v,i) => signature[i] === v) || contentType === 'image/webp' && new TextDecoder().decode(signature.slice(0,4)) === 'RIFF' && new TextDecoder().decode(signature.slice(8,12)) === 'WEBP')) return json({ error: 'Invalid photo file' }, 415, origin)
        const bytes = new Uint8Array(await file.slice(0, 5).arrayBuffer())
        if (contentType === 'application/pdf' && new TextDecoder().decode(bytes) !== '%PDF-') return json({ error: 'The selected file is not a valid PDF' }, 415, origin)

        const key = `${collection}/${investorId}/${photo ? "photos/" : ""}${crypto.randomUUID()}`
        const storedObject = await env.NIC_DOCUMENTS.put(key, file, {
          httpMetadata: { contentType },
          customMetadata: { investorId, uploadedBy: user.id },
        })
        if (!storedObject) return json({ error: 'R2 did not save the document' }, 502, origin)
        const updateQuery = `${collection}?id=eq.${investorId}&${field}=${investor[field] ? `eq.${encodeURIComponent(investor[field])}` : "is.null"}&select=id,${field}`
        const updateResponse = await supabaseRequest(updateQuery, env, authorization, {
          method: 'PATCH',
          headers: { Prefer: 'return=representation' },
          body: JSON.stringify({ [field]: key }),
        })
        const updatedRows = updateResponse.ok ? await updateResponse.json() : []
        if (!updateResponse.ok || updatedRows.length !== 1 || updatedRows[0][field] !== key) {
          await env.NIC_DOCUMENTS.delete(key)
          return json({ error: 'The document could not be linked to this investor' }, 409, origin)
        }
        if (photo && investor[field]) await env.NIC_DOCUMENTS.delete(investor[field])
        return json({ key }, 201, origin)
      }

      if (!investor[field]) return json({ error: photo ? 'No profile photo is attached' : 'No NID document is attached' }, 404, origin)
      if (request.method === 'DELETE') {
        const update = await supabaseRequest(`${collection}?id=eq.${investorId}&${field}=eq.${encodeURIComponent(investor[field])}&select=id`, env, authorization, {
          method: 'PATCH', headers: { Prefer: 'return=representation' }, body: JSON.stringify({ [field]: null }),
        })
        if (!update.ok || !(await update.json()).length) return json({ error: photo ? 'Could not remove profile photo' : 'Could not unlink NID document' }, 502, origin)
        await env.NIC_DOCUMENTS.delete(investor[field])
        return json({ deleted: true }, 200, origin)
      }
      const object = await env.NIC_DOCUMENTS.get(investor[field])
      if (!object) return json({ error: photo ? 'Profile photo was not found in R2' : 'NID document was not found in R2' }, 404, origin)
      const contentType = object.httpMetadata?.contentType || 'application/pdf'
      const extension = contentType === 'application/pdf' ? 'pdf' : contentType.split('/')[1]?.replace(/[^a-z0-9]+/gi, '') || 'image'
      return new Response(object.body, {
        headers: corsHeaders(origin, {
          'Content-Type': contentType,
          'Content-Disposition': `${photo ? 'inline' : 'attachment'}; filename="${photo ? 'profile' : 'investor-nid'}.${extension}"`,
          'Cache-Control': 'private, no-store',
          'X-Content-Type-Options': 'nosniff',
        }),
      })
    } catch (error) {
      console.error('Investor document request failed', error)
      return json({ error: 'The document service encountered an error' }, 500, origin)
    }
  },
}
