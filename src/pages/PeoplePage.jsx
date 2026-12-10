import CardActions, { CardActionGroup } from '../components/CardActions'
import { useConfirmation } from '../lib/confirmation'
import { useFeedbackState } from '../lib/feedback'
import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import ProfilePhoto from '../components/ProfilePhoto'
import { photoRequest } from '../lib/profilePhoto'
import DocumentPreview from '../components/DocumentPreview'

const blank = { first_name: '', last_name: '', phone_number: '', inheritor_name: '', inheritor_phone_number: '', file: null }
const workerUrl = import.meta.env.VITE_R2_WORKER_URL?.replace(/\/$/, '')

async function documentRequest(kind, id, method, file) {
  if (!workerUrl) throw new Error('The document Worker URL is not configured.')
  const { data: { session } } = await supabase.auth.getSession()
  if (!session?.access_token) throw new Error('Your session expired. Sign in again.')
  const body = file ? new FormData() : undefined
  if (body) body.append('file', file)
  const response = await fetch(`${workerUrl}/${kind}/${id}/nic`, { method, headers: { Authorization: `Bearer ${session.access_token}` }, body })
  if (!response.ok) { const result = await response.json().catch(() => ({})); throw new Error(result.error || `Document request failed (HTTP ${response.status}).`) }
  return response
}

export function Register({ kind, title, summary, renderDetails, onChanged, embedded = false }) {
  const Heading = embedded ? 'h2' : 'h1'
  const confirm = useConfirmation()
  const singular = kind === 'facilitators' ? 'Facilitator' : kind === 'partners' ? 'Partner' : 'Muzarib'
  const plural = kind === 'facilitators' ? 'Facilitators' : kind === 'partners' ? 'Partners' : 'Muzaribs'
  const [rows, setRows] = useState([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useFeedbackState('error')
  const [, setNotice] = useFeedbackState('success')
  const [query, setQuery] = useState('')
  const [form, setForm] = useState(blank)
  const [editingId, setEditingId] = useState(null)
  const [modalOpen, setModalOpen] = useState(false)
  const [saving, setSaving] = useState(false)
  const [preview, setPreview] = useState(null)
  const load = useCallback(async () => {
    const columns = 'id, first_name, last_name, phone_number, inheritor_name, inheritor_phone_number, nic_r2_key'
    const { data, error: loadError } = await supabase.from(kind).select(kind === 'facilitators' ? columns : `${columns}, photo_r2_key`).order('last_name').order('first_name')
    if (loadError) setError(loadError.message)
    else { setRows(data); setError('') }
    setLoading(false)
  }, [kind, setError])
  useEffect(() => {
    // oxlint-disable-next-line react/set-state-in-effect -- Load records from Supabase on mount.
    load()
  }, [load])
  const closePreview = useCallback(() => setPreview(null), [])
  const visible = rows.filter((row) => `${row.first_name} ${row.last_name}`.toLocaleLowerCase().includes(query.trim().toLocaleLowerCase()))
  async function save(event) {
    event.preventDefault()
    setSaving(true); setError(''); setNotice('')
    try {
      if (form.file && (!form.file.size || form.file.size > 10 * 1024 * 1024 || !(form.file.type === 'application/pdf' || form.file.type.startsWith('image/')))) throw new Error('Choose a PDF or image of 10 MB or less.')
      if (form.file?.type === 'application/pdf' && new TextDecoder().decode(await form.file.slice(0, 5).arrayBuffer()) !== '%PDF-') throw new Error('Choose a valid PDF file.')
      if (form.file && !workerUrl) throw new Error('The document Worker URL is not configured.')
      const { file } = form
      const values = Object.fromEntries(['first_name', 'last_name', 'phone_number', 'inheritor_name', 'inheritor_phone_number'].map((key) => [key, form[key].trim()]))
      const query = editingId ? supabase.from(kind).update(values).eq('id', editingId) : supabase.from(kind).insert(values)
      const { data, error: saveError } = await query.select('id').single()
      if (saveError) throw saveError
      let uploadError = null
      if (file) try { await documentRequest(kind, data.id, 'POST', file) } catch (failure) { uploadError = failure }
      setModalOpen(false); setForm(blank); setEditingId(null)
      await load()
      onChanged?.()
      if (uploadError) setError(`${singular} saved, but the document upload failed: ${uploadError.message}`)
      else setNotice(`${singular} saved successfully.`)
    } catch (failure) { setError(failure.message) }
    setSaving(false)
  }
  async function remove(row) {
    if (!await confirm(`Delete ${row.first_name} ${row.last_name}? Linked records will prevent deletion.`)) return
    try {
      const { count, error: projectError } = await (kind === 'facilitators' ? supabase.from('investors').select('id', { count: 'exact', head: true }).eq('facilitator_id', row.id) : kind === 'partners' ? supabase.from('project_partners').select('project_id', { count: 'exact', head: true }).eq('partner_id', row.id) : supabase.from('projects').select('id', { count: 'exact', head: true }).eq('muzarib_id', row.id))
      if (projectError) throw projectError
      if (kind === 'facilitators') {
        const { count: allocations, error: allocationError } = await supabase.from('remuneration_allocations').select('id', { count: 'exact', head: true }).eq('facilitator_id', row.id)
        if (allocationError) throw allocationError
        if (allocations) throw new Error('This facilitator has earned remuneration and cannot be deleted.')
      }
      if (count) throw new Error(`This ${singular} has linked records. Remove that association before deleting.`)
      if (row.photo_r2_key) await photoRequest(kind, row.id, 'DELETE')
      if (row.nic_r2_key) await documentRequest(kind, row.id, 'DELETE')
      const { error: deleteError } = await supabase.from(kind).delete().eq('id', row.id)
      if (deleteError) throw deleteError
      await load(); onChanged?.(); setNotice(`${singular} deleted.`)
    } catch (failure) { setError(failure.message) }
  }
  async function openDocument(row) {
    try {
      const response = await documentRequest(kind, row.id, 'GET')
      const blob = await response.blob()
      setPreview({ url: URL.createObjectURL(blob), type: blob.type, name: `${row.first_name}-${row.last_name}-document` })
    } catch (failure) { setError(failure.message) }
  }
  return <section aria-label={plural}>
    <header className="investors-header"><div>{!embedded && <p className="investors-eyebrow">ASMA AFGHAN</p>}<Heading>{title || plural}</Heading><p className="investors-subtitle">{singular} records and inheritance contacts.</p></div><button className="add-investor-button" onClick={() => { setForm(blank); setEditingId(null); setModalOpen(true) }}>+ Add {singular}</button></header>
    {error && <div className="investors-alert" role="alert">{error}</div>}
    {summary}
    <div className="investor-list-heading"><h2>{plural}</h2><span>{visible.length} {visible.length === 1 ? 'person' : 'people'}</span><label className="investor-search"><span className="sr-only">Search {plural}</span><input type="search" value={query} onChange={(event) => setQuery(event.target.value)} placeholder={`Search ${plural}`} /></label></div>
    {loading ? <div className="investors-state"><span className="loader" /></div> : !rows.length ? <div className="investors-empty"><h2>No {plural} yet</h2><p>Add a {singular} to start your register.</p></div> : <div className="investor-cards">{visible.map((row) => {
      function renderCard({ portrait, controls } = {}) {
        return <article className="investor-card person-card" key={row.id}>
          <div className="project-card-main">{portrait || <div className="project-icon" aria-hidden="true">◇</div>}<div className="project-title"><h2>{row.first_name} {row.last_name}</h2><p>{row.phone_number}</p></div></div>
          <div className="project-card-summary person-card-summary"><div><span>Inheritor</span><strong>{row.inheritor_name}</strong></div><div><span>Inheritor number</span><strong>{row.inheritor_phone_number}</strong></div></div>
          {renderDetails?.(row)}
          <CardActions>
            <CardActionGroup label="Record"><button type="button" onClick={() => { setForm({ ...blank, ...row }); setEditingId(row.id); setModalOpen(true) }}>Edit</button><button type="button" className="record-delete" onClick={() => remove(row)}>Delete</button></CardActionGroup>
            <CardActionGroup label="NID document">{row.nic_r2_key ? <button type="button" onClick={() => openDocument(row)}>View NID document</button> : <label className="project-attach">Attach NID document<input aria-label={`Attach NID document for ${row.first_name} ${row.last_name}`} type="file" accept="application/pdf,image/*" onChange={async (event) => { const file = event.target.files?.[0]; if (!file) return; try { await documentRequest(kind, row.id, 'POST', file); await load(); setNotice('Document attached.') } catch (failure) { setError(failure.message) } event.target.value = '' }} /></label>}</CardActionGroup>
            {controls && <CardActionGroup label="Profile photo">{controls}</CardActionGroup>}
          </CardActions>
        </article>
      }
      return kind === 'facilitators' ? renderCard() : <ProfilePhoto key={row.id} kind={kind} person={row} onChanged={load}>{renderCard}</ProfilePhoto>
    })}</div>}

    <DocumentPreview preview={preview} onClose={closePreview} />
    {modalOpen && <div className="modal-backdrop" onMouseDown={(event) => { if (event.target === event.currentTarget && !saving) setModalOpen(false) }}><section className="investor-modal" role="dialog" aria-modal="true" aria-labelledby="partner-modal-title"><header className="modal-header"><div><p className="investors-eyebrow">{singular.toUpperCase()} REGISTER</p><h2 id="partner-modal-title">{editingId ? `Edit ${singular}` : `Add ${singular}`}</h2></div><button className="modal-close" disabled={saving} onClick={() => setModalOpen(false)} aria-label="Close">×</button></header><form className="investor-form" onSubmit={save}><div className="form-two-col"><label>First name<input required value={form.first_name} onChange={(event) => setForm({ ...form, first_name: event.target.value })} /></label><label>Last name<input required value={form.last_name} onChange={(event) => setForm({ ...form, last_name: event.target.value })} /></label></div><label className="full-label">Number<input required type="tel" value={form.phone_number} onChange={(event) => setForm({ ...form, phone_number: event.target.value })} /></label><div className="form-two-col"><label>Inheritor name<input required value={form.inheritor_name} onChange={(event) => setForm({ ...form, inheritor_name: event.target.value })} /></label><label>Inheritor number<input required type="tel" value={form.inheritor_phone_number} onChange={(event) => setForm({ ...form, inheritor_phone_number: event.target.value })} /></label></div>{(!editingId || !rows.find((row) => row.id === editingId)?.nic_r2_key) && <label className="project-file-picker">NID document (PDF or image, up to 10 MB)<input type="file" accept="application/pdf,image/*" onChange={(event) => setForm({ ...form, file: event.target.files?.[0] || null })} /><span>{form.file?.name || 'Choose file'}</span></label>}{error && <p className="error-message" role="alert">{error}</p>}<footer className="modal-actions"><button className="cancel-button" type="button" disabled={saving} onClick={() => setModalOpen(false)}>Cancel</button><button className="add-investor-button" disabled={saving}>{saving ? 'Saving…' : `Save ${singular}`}</button></footer></form></section></div>}
  </section>
}
export default function PeoplePage({ kind, onNavigate }) {
  return <div className="investors-page">
    <div className="register-switch" role="group" aria-label="Register type">
      <button type="button" aria-pressed={kind === 'muzaribs'} onClick={() => onNavigate('muzaribs')}>Muzarib</button>
      <button type="button" aria-pressed={kind === 'partners'} onClick={() => onNavigate('partners')}>Partners</button>
    </div>
    <Register key={kind} kind={kind} />
  </div>
}
