import CardActions, { CardActionGroup } from '../components/CardActions'
import { useConfirmation } from '../lib/confirmation'
import { useFeedbackState } from '../lib/feedback'
import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import DocumentPreview from '../components/DocumentPreview'
import InvestorShares from '../components/InvestorShares'
import ProjectSettlement from '../components/ProjectSettlement'
import ProjectInstallments from '../components/ProjectInstallments'
import { projectCardTotals } from '../lib/projectCardTotals'
import { kabulDate, projectDays } from '../lib/projectDays'

const emptyProject = { name: '', code_number: '', organization: '', location: '', total_price: '', project_base: '', start_date: '', end_date: '', status: 'in_progress', note: '', muzarib_id: '', partner_ids: [], files: [] }
const statusLabels = { in_progress: 'In progress', submitted: 'Submitted', completed: 'Completed' }
const workerUrl = import.meta.env.VITE_R2_WORKER_URL?.replace(/\/$/, '')

function formatPrice(value) {
  return Number(value).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
}

async function token() {
  const { data: { session } } = await supabase.auth.getSession()
  if (!session?.access_token) throw new Error('Your session expired. Sign in again.')
  return session.access_token
}

function ProjectsPage() {
  const confirm = useConfirmation()
  const [projects, setProjects] = useState([])
  const [partners, setPartners] = useState([])
  const [muzaribs, setMuzaribs] = useState([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useFeedbackState('error')
  const [, setNotice] = useFeedbackState('success')
  const [today, setToday] = useState(kabulDate)
  useEffect(() => {
    const timer = window.setInterval(() => setToday(kabulDate()), 60000)
    return () => window.clearInterval(timer)
  }, [])
  const [query, setQuery] = useState('')
  const [typeFilter, setTypeFilter] = useState('')
  const [statusFilter, setStatusFilter] = useState('')
  const [expandedId, setExpandedId] = useState(null)
  const [modalOpen, setModalOpen] = useState(false)
  const [editingId, setEditingId] = useState(null)
  const [form, setForm] = useState(emptyProject)
  const [saving, setSaving] = useState(false)
  const [uploadingId, setUploadingId] = useState(null)
  const [updatingId, setUpdatingId] = useState(null)
  const [preview, setPreview] = useState(null)
  const [settlement, setSettlement] = useState(null)
  const closePreview = useCallback(() => setPreview(null), [])

  const loadProjects = useCallback(async () => {
    const { data: rows, error: projectError } = await supabase.from('projects')
      .select('id, name, code_number, organization, location, total_price, project_base, muzarib_id, start_date, end_date, status, note, created_at, project_partners(partner_id), project_expenses(expense_type, amount), project_financial_settings(tax_percentage), project_expense_types(expense_type, enabled), project_installments(id, amount, received_date, note, created_at)')
      .order('created_at', { ascending: false })
    if (projectError) { setError(projectError.message); setLoading(false); return }
    if (!rows.length) { setProjects([]); setError(''); setLoading(false); return }
    const { data: documents, error: documentError } = await supabase.from('project_documents')
      .select('id, project_id, file_name, content_type, created_at')
      .in('project_id', rows.map((row) => row.id))
      .order('created_at', { ascending: false })
    if (documentError) { setError(documentError.message); setLoading(false); return }
    const byProject = new Map()
    for (const document of documents) byProject.set(document.project_id, [...(byProject.get(document.project_id) ?? []), document])
    setProjects(rows.map((row) => ({ ...row, documents: byProject.get(row.id) ?? [], installments: [...(row.project_installments || [])].sort((a, b) => b.received_date.localeCompare(a.received_date) || b.created_at.localeCompare(a.created_at)) })))
    setError('')
    setLoading(false)
  }, [setError])

  useEffect(() => {
    // oxlint-disable-next-line react/set-state-in-effect -- Load projects on mount.
    loadProjects()
    supabase.from('partners').select('id, first_name, last_name').order('last_name').then(({ data, error: listError }) => { if (listError) setError(listError.message); else setPartners(data) })
    supabase.from('muzaribs').select('id, first_name, last_name').order('last_name').then(({ data, error: listError }) => { if (listError) setError(listError.message); else setMuzaribs(data) })
  }, [loadProjects, setError])

  async function uploadDocument(projectId, file) {
    if (!workerUrl) throw new Error('The document Worker URL is not configured.')
    if (!file.size || file.size > 10 * 1024 * 1024) throw new Error('Each file must be 10 MB or smaller.')
    const body = new FormData()
    body.append('file', file)
    const response = await fetch(`${workerUrl}/projects/${projectId}/documents`, { method: 'POST', headers: { Authorization: `Bearer ${await token()}` }, body })
    const result = await response.json().catch(() => ({}))
    if (!response.ok) throw new Error(result.error || `Upload failed (HTTP ${response.status}).`)
  }

  async function saveProject(event) {
    event.preventDefault()
    const wasEditing = Boolean(editingId)
    setError('')
    setNotice('')
    if (form.start_date && form.end_date && form.end_date < form.start_date) { setError('End date must be on or after the start date.'); return }
    if (form.project_base === 'Muzarebah' && !form.muzarib_id) { setError('Select a Muzarib for this project.'); return }
    if (form.project_base === 'Musharekah' && !form.partner_ids.length) { setError('Select at least one partner for this project.'); return }
    if (form.files.length && !workerUrl) { setError('The document Worker URL is not configured.'); return }
    setSaving(true)
    const payload = {
      name: form.name.trim() || null, code_number: form.code_number.trim() || null, organization: form.organization.trim() || null, location: form.location.trim() || null,
      total_price: form.total_price === '' ? null : Number(form.total_price), project_base: form.project_base || null, muzarib_id: form.project_base === 'Muzarebah' ? form.muzarib_id : null, start_date: form.start_date || null, end_date: form.end_date || null, status: form.status, note: form.note.trim(),
    }
    const { data: project, error: createError } = await supabase.rpc('save_project_with_partners', { p_id: editingId, p_values: payload, p_partner_ids: form.project_base === 'Musharekah' ? form.partner_ids : [] }).single()
    if (createError) { setError(createError.message); setSaving(false); return }
    const failed = []
    for (const file of form.files) {
      try { await uploadDocument(project.id, file) }
      catch (uploadError) { failed.push(`${file.name}: ${uploadError.message}`) }
    }
    setSaving(false)
    setForm(emptyProject)
    setEditingId(null)
    setModalOpen(false)
    setExpandedId(project.id)
    await loadProjects()
    if (failed.length) setError(`Project saved, but some documents failed to upload: ${failed.join('; ')}`)
    else setNotice(wasEditing ? 'Project updated successfully.' : 'Project added successfully.')
  }


  function editProject(project) {
    setEditingId(project.id)
    setForm({ ...emptyProject, ...project, partner_ids: project.project_partners.map((link) => link.partner_id), total_price: String(project.total_price ?? ''), start_date: project.start_date || '', end_date: project.end_date || '', muzarib_id: project.muzarib_id || '', files: [] })
    setError('')
    setModalOpen(true)
  }

  async function deleteProject(project) {
    if (project.status !== 'in_progress') { setError('Submitted and completed projects cannot be deleted because their expenses are locked.'); return }
    if (project.installments.length) { setError('Projects with installment receipts cannot be deleted.'); return }
    if (!await confirm(`Delete ${project.name} and all its expenses, settings, and documents?`)) return
    setUpdatingId(project.id); setError(''); setNotice('')
    try {
      for (const document of project.documents) await deleteDocument(project, document, false)
      const { error: deleteError } = await supabase.from('projects').delete().eq('id', project.id)
      if (deleteError) throw deleteError
      if (expandedId === project.id) setExpandedId(null)
      await loadProjects()
      setNotice('Project deleted.')
    } catch (deleteError) { setError(deleteError.message) }
    setUpdatingId(null)
  }

  async function renameDocument(document) {
    const name = window.prompt('Document name', document.file_name)?.trim()
    if (!name || name === document.file_name) return
    const { error: renameError } = await supabase.from('project_documents').update({ file_name: name }).eq('id', document.id)
    if (renameError) setError(renameError.message)
    else { await loadProjects(); setNotice('Document renamed.') }
  }

  async function deleteDocument(project, document, refresh = true) {
    if (!workerUrl) throw new Error('The document Worker URL is not configured.')
    const response = await fetch(`${workerUrl}/projects/${project.id}/documents/${document.id}`, { method: 'DELETE', headers: { Authorization: `Bearer ${await token()}` } })
    if (!response.ok) {
      const body = await response.json().catch(() => ({}))
      throw new Error(body.error || 'Could not delete document.')
    }
    if (refresh) { await loadProjects(); setNotice('Document deleted.') }
  }

  async function attachDocuments(project, event) {
    const files = Array.from(event.target.files ?? [])
    if (!files.length) return
    setUploadingId(project.id)
    setError('')
    const failed = []
    for (const file of files) {
      try { await uploadDocument(project.id, file) }
      catch (uploadError) { failed.push(`${file.name}: ${uploadError.message}`) }
    }
    await loadProjects()
    setUploadingId(null)
    event.target.value = ''
    if (failed.length) setError(`Some documents failed to upload: ${failed.join('; ')}`)
    else setNotice('Documents attached successfully.')
  }

  function updateStatus(project, status) {
    if (status === project.status) return
    if (status === 'submitted' || status === 'completed') {
      setError(''); setSettlement({ project, target: status })
    } else setError('Submitted projects cannot be reopened because their investor shares are frozen.')
  }

  async function previewDocument(project, document) {
    try {
      if (!workerUrl) throw new Error('The document Worker URL is not configured.')
      const response = await fetch(`${workerUrl}/projects/${project.id}/documents/${document.id}`, { headers: { Authorization: `Bearer ${await token()}` } })
      if (!response.ok) {
        const result = await response.json().catch(() => ({}))
        throw new Error(result.error || 'Could not download document.')
      }
      const blob = await response.blob()
      setPreview({ url: URL.createObjectURL(blob), type: blob.type || document.content_type || '', name: document.file_name })
    } catch (downloadError) { setError(downloadError.message) }
  }

  const visible = projects.filter((project) =>
    (!typeFilter || project.project_base === typeFilter) &&
    (!statusFilter || project.status === statusFilter) &&
    `${project.name} ${project.code_number} ${project.organization} ${project.location}`.toLocaleLowerCase().includes(query.trim().toLocaleLowerCase())
  )
  const filtersActive = Boolean(query || typeFilter || statusFilter)
  function clearFilters() { setQuery(''); setTypeFilter(''); setStatusFilter('') }

  return <section className="investors-page projects-page" aria-label="Projects">
    <header className="investors-header"><div><p className="investors-eyebrow">ASMA AFGHAN</p><h1>Projects</h1><p className="investors-subtitle">Project records, status, and documents.</p></div><button className="add-investor-button" onClick={() => { setError(''); setEditingId(null); setForm(emptyProject); setModalOpen(true) }}><span aria-hidden="true">+</span> Add project</button></header>

    {error && <div className="investors-alert" role="alert">{error}</div>}
    <div className="investor-list-heading"><h2>All projects</h2><span>{visible.length} {visible.length === 1 ? 'project' : 'projects'}</span><label className="investor-search"><span className="sr-only">Search projects</span><input type="search" value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search projects" /></label></div>
    <div className="project-filters" role="group" aria-label="Filter projects">
      <label>Project type<select value={typeFilter} onChange={(event) => setTypeFilter(event.target.value)}><option value="">All types</option><option value="Muzarebah">Muzarebah</option><option value="Musharekah">Musharekah</option><option value="Murabeha">Murabeha</option></select></label>
      <label>Status<select value={statusFilter} onChange={(event) => setStatusFilter(event.target.value)}><option value="">All statuses</option>{Object.entries(statusLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>
      {filtersActive && <button type="button" className="cancel-button" onClick={clearFilters}>Clear filters</button>}
      {!loading && <p role="status">Showing {visible.length} of {projects.length} projects</p>}
    </div>
    {loading ? <div className="investors-state"><span className="loader" /></div> : projects.length === 0 ? <div className="investors-empty"><h2>No projects yet</h2><p>Add your first project to start the register.</p><button className="add-investor-button secondary" onClick={() => setModalOpen(true)}>Add project</button></div> : visible.length === 0 ? <div className="investors-empty investor-search-empty"><h2>No matching projects</h2><p>Try another project type, status, or search term.</p><button type="button" className="cancel-button" onClick={clearFilters}>Clear filters</button></div> : <div className="investor-cards">{visible.map((project) => {
      const expanded = expandedId === project.id
      const totals = projectCardTotals(project)
      const days = projectDays(project.start_date, today)
      return <article className="investor-card project-card" key={project.id}>
        <div className="project-card-main"><div className="project-title"><h2>{project.name || project.code_number || 'Unnamed project'}</h2></div><button type="button" className="investor-expand project-details-toggle" aria-expanded={expanded} aria-controls={`project-details-${project.id}`} onClick={() => setExpandedId(expanded ? null : project.id)}>{expanded ? 'Hide details' : 'View details'} <span aria-hidden="true">{expanded ? '⌃' : '⌄'}</span></button></div>
        <div className="project-card-summary"><div><span>Total price</span><strong>{project.total_price == null ? '—' : formatPrice(project.total_price)}</strong></div><div><span>Total Investment</span><strong>{formatPrice(totals.investment)}</strong></div><div><span>Total expenses</span><strong>{formatPrice(totals.expenses)}</strong></div></div>


        {expanded && <div className="project-expanded" id={`project-details-${project.id}`}>
          <div className="project-detail-metadata">
            <div className="project-note"><span>Code number</span><p>{project.code_number || '—'}</p></div>
            <div className="project-note"><span>Organization</span><p>{project.organization || '—'}</p></div>
            <div className="project-note"><span>Location</span><p>{project.location || '—'}</p></div>
            <div className="project-note"><span>Status</span><p>{statusLabels[project.status]}</p></div>
            <div className="project-note"><span>Start date</span><p>{project.start_date || '—'}</p></div>
            <div className="project-note"><span>End date</span><p>{project.end_date || '—'}</p></div>
            {days && <div className="project-note"><span>Project age</span><p>{days.startsIn ? `Starts in ${days.startsIn} ${days.startsIn === 1 ? 'day' : 'days'}` : days.elapsed === 0 ? 'Started today' : `Started ${days.elapsed} ${days.elapsed === 1 ? 'day' : 'days'} ago`}</p></div>}
          </div>
          <CardActions><CardActionGroup label="Record"><button type="button" onClick={() => editProject(project)}>Edit project</button><button type="button" className="record-delete" disabled={updatingId === project.id || project.status !== 'in_progress' || project.installments.length > 0} onClick={() => deleteProject(project)}>Delete project</button></CardActionGroup>{['in_progress', 'submitted'].includes(project.status) && <CardActionGroup label="Project workflow">{['in_progress', 'submitted'].includes(project.status) && <button type="button" className="add-investor-button" disabled={updatingId === project.id} onClick={() => updateStatus(project, project.status === 'in_progress' ? 'submitted' : 'completed')}>{project.status === 'in_progress' ? 'Submit' : 'Complete'}</button>}{project.status === 'submitted' && <button type="button" className="cancel-button" onClick={() => setExpandedId(project.id)}>Installments / receive money</button>}</CardActionGroup>}</CardActions>
          {(project.status === 'submitted' || project.installments.length > 0) && <ProjectInstallments project={project} onSaved={loadProjects} />}<InvestorShares key={`${project.id}-${project.status}-${project.start_date}`} projectId={project.id} /><div className="project-note"><span>Project base</span><p>{project.project_base || '—'}</p></div>{project.project_base === 'Muzarebah' && <div className="project-note"><span>Muzarib</span><p>{muzaribs.find((person) => person.id === project.muzarib_id)?.first_name} {muzaribs.find((person) => person.id === project.muzarib_id)?.last_name}</p></div>}{project.project_base === 'Musharekah' && <div className="project-note"><span>Partners</span><p>{project.project_partners.map((link) => { const person = partners.find((item) => item.id === link.partner_id); return person ? `${person.first_name} ${person.last_name}` : 'Unknown partner' }).join(', ') || 'No partners selected'}</p></div>}<div className="project-note"><span>Note</span><p>{project.note || '—'}</p></div><div className="project-doc-heading"><div><h3>Documents</h3><p>{project.documents.length} attached</p></div><label className="cancel-button project-attach">{uploadingId === project.id ? 'Uploading…' : '+ Attach documents'}<input type="file" multiple accept="application/pdf,image/*,.doc,.docx,.xls,.xlsx,.txt" disabled={uploadingId === project.id} onChange={(event) => attachDocuments(project, event)} /></label></div>{project.documents.length ? <div className="project-doc-list">{project.documents.map((document) => <div className="record-document" key={document.id}><button type="button" onClick={() => previewDocument(project, document)}><span>▤</span>{document.file_name}<small>View</small></button><button type="button" onClick={() => renameDocument(document)}>Rename</button><button type="button" className="record-delete" onClick={async () => { if (!await confirm(`Delete ${document.file_name}?`)) return; try { await deleteDocument(project, document) } catch (deleteError) { setError(deleteError.message) } }}>Delete</button></div>)}</div> : <p className="investment-empty">No documents attached yet.</p>}</div>}
      </article>
    })}</div>}
    {settlement && <ProjectSettlement project={settlement.project} target={settlement.target} onClose={() => setSettlement(null)} onSaved={async () => { setExpandedId(settlement.project.id); await loadProjects() }} />}
    <DocumentPreview preview={preview} onClose={closePreview} />
    {modalOpen && <div className="modal-backdrop" onMouseDown={(event) => { if (event.target === event.currentTarget && !saving) setModalOpen(false) }}><section className="investor-modal project-modal" role="dialog" aria-modal="true" aria-labelledby="project-modal-title"><header className="modal-header"><div><p className="investors-eyebrow">PROJECT REGISTER</p><h2 id="project-modal-title">{editingId ? 'Edit project' : 'Add project'}</h2></div><button className="modal-close" disabled={saving} onClick={() => setModalOpen(false)} aria-label="Close">×</button></header><form className="investor-form" onSubmit={saveProject}>
      <div className="form-two-col"><label>Project name<input value={form.name} onChange={(event) => setForm({ ...form, name: event.target.value })} autoFocus /></label><label>Code number<input value={form.code_number} onChange={(event) => setForm({ ...form, code_number: event.target.value })} /></label></div>
      <div className="form-two-col project-form-row"><label>Respective organization<input value={form.organization} onChange={(event) => setForm({ ...form, organization: event.target.value })} /></label><label>Location<input value={form.location} onChange={(event) => setForm({ ...form, location: event.target.value })} /></label></div>
      <div className="form-two-col project-form-row"><label>Total price<input type="number" min="0" step="0.01" value={form.total_price} onChange={(event) => setForm({ ...form, total_price: event.target.value })} /></label><label>Project status<select disabled title="Use Submit or Complete on the project to review investor amounts." value={form.status} onChange={(event) => setForm({ ...form, status: event.target.value })}><option value="in_progress">In progress</option><option value="submitted">Submitted</option><option value="completed">Completed</option></select></label></div>
      <label className="full-label">Project base<select value={form.project_base} onChange={(event) => setForm({ ...form, project_base: event.target.value })}><option value="">Select project base</option><option value="Muzarebah">Muzarebah</option><option value="Murabeha">Murabeha</option><option value="Musharekah">Musharekah</option></select></label>
      {form.project_base === 'Muzarebah' && <label className="full-label">Muzarib<select required value={form.muzarib_id} onChange={(event) => setForm({ ...form, muzarib_id: event.target.value })}><option value="">Select Muzarib</option>{muzaribs.map((person) => <option key={person.id} value={person.id}>{person.first_name} {person.last_name}</option>)}</select></label>}
      {form.project_base === 'Musharekah' && <fieldset className="partner-picker"><legend>Partners (select one or more)</legend>{partners.length ? partners.map((person) => <label key={person.id}><input type="checkbox" checked={form.partner_ids.includes(person.id)} onChange={(event) => setForm({ ...form, partner_ids: event.target.checked ? [...form.partner_ids, person.id] : form.partner_ids.filter((id) => id !== person.id) })} />{person.first_name} {person.last_name}</label>) : <p>Add partners on the Partners page first.</p>}</fieldset>}
      <div className="form-two-col project-form-row"><label>Start date<input type="date" value={form.start_date} onChange={(event) => setForm({ ...form, start_date: event.target.value })} /></label>{editingId && <label>End date<input type="date" min={form.start_date || undefined} value={form.end_date} onChange={(event) => setForm({ ...form, end_date: event.target.value })} /></label>}</div>
      <label className="full-label investment-note-label">Note<textarea rows="3" value={form.note} onChange={(event) => setForm({ ...form, note: event.target.value })} /></label>
      <label className="project-file-picker">Attach documents (contracts, PDFs, images, or office files)<input type="file" multiple accept="application/pdf,image/*,.doc,.docx,.xls,.xlsx,.txt" onChange={(event) => setForm({ ...form, files: Array.from(event.target.files ?? []) })} /><span>{form.files.length ? form.files.map((file) => file.name).join(', ') : 'Choose files · 10 MB each'}</span></label>
      <footer className="modal-actions"><button className="cancel-button" type="button" disabled={saving} onClick={() => setModalOpen(false)}>Cancel</button><button className="add-investor-button" type="submit" disabled={saving}>{saving ? 'Saving…' : editingId ? 'Save changes' : 'Save project'}</button></footer>
    </form></section></div>}
  </section>
}

export default ProjectsPage
