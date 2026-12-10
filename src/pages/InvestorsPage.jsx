import CardActions, { CardActionGroup } from '../components/CardActions'
import { useConfirmation } from '../lib/confirmation'
import { useFeedbackState } from '../lib/feedback'
import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { downloadInvestorReport, downloadReceipt } from '../receipt'
import ProfilePhoto from '../components/ProfilePhoto'
import { photoRequest } from '../lib/profilePhoto'
import DocumentPreview from '../components/DocumentPreview'
import { investmentTotals, investmentLabel } from '../lib/investmentBalance'
import { loadInvestorPool, readPoolRows } from '../lib/investorPoolData'

const emptyForm = {
  firstName: '',
  lastName: '',
  investmentFacilitator: '',
  facilitatorId: '',
  contactNumbers: [''],
  inheritorName: '',
  inheritorContactNumbers: [''],
  nicFile: null,
  initialAmount: '',
  initialDate: '',
  initialNote: '',
}

function phoneList(contacts, type) {
  return contacts.filter((contact) => contact.contact_type === type).map((contact) => contact.phone_number)
}

function displayPhones(phones) {
  return phones.length ? phones.join(', ') : '—'
}

function formatAmount(amount) {
  return amount.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
}

function validDocument(file) {
  if (!file || file.size === 0 || file.size > 10 * 1024 * 1024) return false
  return file.type === 'application/pdf' || file.type.startsWith('image/')
}

function InvestorsPage({ cash }) {
  const confirm = useConfirmation()
  const [investors, setInvestors] = useState([])
  const [pool, setPool] = useState(null)
  const [poolError, setPoolError] = useState('')
  const [facilitators, setFacilitators] = useState([])
  const [expandedInvestorId, setExpandedInvestorId] = useState(null)
  const [investorQuery, setInvestorQuery] = useState('')
  const [loading, setLoading] = useState(true)
  const [loadError, setLoadError] = useFeedbackState('error')
  const [modalOpen, setModalOpen] = useState(false)
  const [editingInvestorId, setEditingInvestorId] = useState(null)
  const [form, setForm] = useState(emptyForm)
  const [saving, setSaving] = useState(false)
  const [formError, setFormError] = useFeedbackState('error')
  const [, setNotice] = useFeedbackState('success')
  const [downloadingId, setDownloadingId] = useState('')
  const [preview, setPreview] = useState(null)
  const closePreview = useCallback(() => setPreview(null), [])
  const [uploadingId, setUploadingId] = useState('')
  const [investmentInvestor, setInvestmentInvestor] = useState(null)
  const [editingInvestmentId, setEditingInvestmentId] = useState(null)
  const [investmentForm, setInvestmentForm] = useState(() => ({ amount: '', date: '', note: '' }))
  const [investmentKind, setInvestmentKind] = useState('deposit')
  const [investmentSaving, setInvestmentSaving] = useState(false)
  const [investmentError, setInvestmentError] = useFeedbackState('error')
  const workerUrl = import.meta.env.VITE_R2_WORKER_URL?.replace(/\/$/, '')
  const overall = investmentTotals(investors.flatMap((investor) => investor.investments))
  const poolRows = new Map((pool?.rows || []).map((row) => [row.id, row]))
  const balanceAmount = (value) => value == null ? 'Unavailable' : formatAmount(value)
  const visibleInvestors = investors.filter((investor) => `${investor.first_name} ${investor.last_name}`.toLocaleLowerCase().includes(investorQuery.trim().toLocaleLowerCase()))

  const loadInvestors = useCallback(async () => {
    window.dispatchEvent(new Event('cash-changed'))
    setPool(null)
    setPoolError('')
    let investorRows
    try {
      investorRows = await readPoolRows(supabase, 'investors', 'id, first_name, last_name, inheritor_name, investment_facilitator, facilitator_id, nic_r2_key, photo_r2_key, created_at')
      investorRows.sort((a, b) => a.last_name.localeCompare(b.last_name) || a.first_name.localeCompare(b.first_name))
    } catch (error) {
      setLoadError(error.message)
      setLoading(false)
      return
    }
    const { data: facilitatorRows, error: facilitatorError } = await supabase.from('facilitators').select('id, first_name, last_name, phone_number').order('last_name').order('first_name')
    if (facilitatorError) { setLoadError(facilitatorError.message); setLoading(false); return }
    setFacilitators(facilitatorRows)
    setLoadError('')
    if (investorRows.length === 0) {
      setInvestors([])
      setPool({ rows: [], cash: 0, invested: 0, total: 0, unavailableProjects: [], unallocated: 0 })
      setLoading(false)
      return
    }
    const { data: contacts, error: contactsError } = await supabase
      .from('investor_contacts')
      .select('id, investor_id, contact_type, phone_number')
      .in('investor_id', investorRows.map((investor) => investor.id))
      .order('created_at', { ascending: true })
    if (contactsError) {
      setLoadError(contactsError.message)
      setLoading(false)
      return
    }
    let investments
    try {
      investments = await readPoolRows(supabase, 'investments', 'id, investor_id, amount, investment_date, note, kind, created_at, settlement_project_id')
      investments.sort((a, b) => (b.investment_date || '').localeCompare(a.investment_date || '') || b.created_at.localeCompare(a.created_at))
    } catch (error) {
      setLoadError(error.message)
      setLoading(false)
      return
    }
    const investmentsByInvestor = new Map()
    for (const investment of investments) {
      const list = investmentsByInvestor.get(investment.investor_id) ?? []
      list.push(investment)
      investmentsByInvestor.set(investment.investor_id, list)
    }
    const contactsByInvestor = new Map()
    for (const contact of contacts) {
      const list = contactsByInvestor.get(contact.investor_id) ?? []
      list.push(contact)
      contactsByInvestor.set(contact.investor_id, list)
    }
    const nextInvestors = investorRows.map((investor) => ({
      ...investor,
      contacts: contactsByInvestor.get(investor.id) ?? [],
      investments: investmentsByInvestor.get(investor.id) ?? [],
    }))
    setInvestors(nextInvestors)
    try { setPool(await loadInvestorPool(supabase, nextInvestors)) }
    catch (error) { setPoolError(`Investor cash and invested balances could not be loaded: ${error.message}`) }
    setLoading(false)
  }, [setLoadError])

  useEffect(() => {
    // oxlint-disable-next-line react/set-state-in-effect -- Load data from Supabase when the page mounts.
    loadInvestors()
  }, [loadInvestors])

  function updateField(field, value) {
    setForm((current) => ({ ...current, [field]: value }))
  }

  function updatePhone(field, index, value) {
    setForm((current) => ({
      ...current,
      [field]: current[field].map((phone, phoneIndex) => phoneIndex === index ? value : phone),
    }))
  }

  function addPhone(field) {
    setForm((current) => ({ ...current, [field]: [...current[field], ''] }))
  }

  function removePhone(field, index) {
    setForm((current) => ({ ...current, [field]: current[field].filter((_, phoneIndex) => phoneIndex !== index) }))
  }

  async function uploadNicFile(investorId, file) {
    if (!workerUrl) throw new Error('The R2 Worker URL is not configured.')
    if (!validDocument(file)) throw new Error('Choose a PDF or image of 10 MB or less.')
    if (file.type === 'application/pdf') {
      const signature = new TextDecoder().decode(await file.slice(0, 5).arrayBuffer())
      if (signature !== '%PDF-') throw new Error('Choose a valid PDF file.')
    }
    const { data: { session } } = await supabase.auth.getSession()
    if (!session?.access_token) throw new Error('Your session expired. Sign in again.')

    const body = new FormData()
    body.append('file', file)
    let response
    try {
      response = await fetch(`${workerUrl}/investors/${investorId}/nic`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${session.access_token}` },
        body,
      })
    } catch {
      throw new Error('Could not reach the R2 Worker. Check its URL and allowed origins.')
    }
    const result = await response.json().catch(() => ({}))
    if (!response.ok) throw new Error(result.error || `NID document upload failed (HTTP ${response.status}).`)
  }

  async function handleSubmit(event) {
    event.preventDefault()
    setSaving(true)
    setFormError('')
    setNotice('')
    if (!workerUrl && form.nicFile) {
      setFormError('Set VITE_R2_WORKER_URL to enable NID document uploads.')
      setSaving(false)
      return
    }
    if (form.nicFile) {
      if (!validDocument(form.nicFile)) {
        setFormError('Choose a PDF or image of 10 MB or less.')
        setSaving(false)
        return
      }
      if (form.nicFile.type === 'application/pdf') {
        const signature = new TextDecoder().decode(await form.nicFile.slice(0, 5).arrayBuffer())
        if (signature !== '%PDF-') {
          setFormError('Choose a valid PDF file.')
          setSaving(false)
          return
        }
      }
    }

    const initialAmount = form.initialAmount === '' ? null : Number(form.initialAmount)
    if (initialAmount !== null && (!Number.isFinite(initialAmount) || initialAmount <= 0)) {
      setFormError('Enter an initial investment amount greater than zero when provided.')
      setSaving(false)
      return
    }
    if (editingInvestorId) {
      const { error: updateError } = await supabase.rpc('update_investor_with_registered_facilitator', {
        p_keep_legacy: form.facilitatorId === 'legacy',
        p_investor_id: editingInvestorId, p_first_name: form.firstName.trim(), p_last_name: form.lastName.trim(),
        p_contact_numbers: form.contactNumbers.map((phone) => phone.trim()).filter(Boolean),
        p_inheritor_name: form.inheritorName.trim(),
        p_facilitator_id: form.facilitatorId && form.facilitatorId !== 'legacy' ? form.facilitatorId : null,
        p_inheritor_contact_numbers: form.inheritorContactNumbers.map((phone) => phone.trim()).filter(Boolean),
      })
      if (updateError) { setFormError(updateError.message); setSaving(false); return }
      let uploadError = null
      if (form.nicFile) try { await uploadNicFile(editingInvestorId, form.nicFile) } catch (error) { uploadError = error }
      setEditingInvestorId(null); setForm(emptyForm); setModalOpen(false); setSaving(false)
      await loadInvestors()
      if (uploadError) setLoadError(`Investor updated, but NID upload failed: ${uploadError.message}`)
      else setNotice('Investor updated.')
      return
    }
    const { data: created, error: createError } = await supabase.rpc('create_investor_with_registered_facilitator', {
      p_first_name: form.firstName.trim(),
      p_last_name: form.lastName.trim(),
      p_contact_numbers: form.contactNumbers.map((phone) => phone.trim()).filter(Boolean),
      p_inheritor_name: form.inheritorName.trim(),
        p_facilitator_id: form.facilitatorId && form.facilitatorId !== 'legacy' ? form.facilitatorId : null,
      p_inheritor_contact_numbers: form.inheritorContactNumbers.map((phone) => phone.trim()).filter(Boolean),
      p_amount: initialAmount,
      p_investment_date: form.initialDate || null,
      p_note: form.initialNote.trim(),
    })
    if (createError) {
      setFormError(createError.message)
      setSaving(false)
      return
    }

    const { investor_id: investorId, investment_id: investmentId } = created[0]
    let uploadError = null
    if (form.nicFile) {
      try {
        await uploadNicFile(investorId, form.nicFile)
      } catch (error) {
        uploadError = error
      }
    }
    setForm(emptyForm)
    setModalOpen(false)
    await loadInvestors()
    setSaving(false)
    if (uploadError) {
      setLoadError(`Investor and investment saved without the NID document: ${uploadError.message} Use Attach NID to try again.`)
    } else {
      setNotice(investmentId ? 'Investor and initial investment added. Your PDF receipt is downloading.' : 'Investor added successfully.')
    }
    try {
      if (investmentId) await downloadReceipt({ first_name: form.firstName.trim(), last_name: form.lastName.trim() }, { id: investmentId, amount: initialAmount, investment_date: form.initialDate || null, note: form.initialNote.trim(), kind: 'deposit' })
    } catch (receiptError) {
      setLoadError(`Investor and investment saved, but receipt download failed: ${receiptError.message}`)
    }
  }

  async function attachNic(investor, event) {
    const input = event.target
    const file = input.files?.[0]
    if (!file) return
    setUploadingId(investor.id)
    setLoadError('')
    setNotice('')
    try {
      await uploadNicFile(investor.id, file)
      await loadInvestors()
      setNotice('NID document attached successfully.')
    } catch (error) {
      setLoadError(`NID document upload failed: ${error.message}`)
    } finally {
      input.value = ''
      setUploadingId('')
    }
  }

  async function previewNic(investor) {
    if (!workerUrl) {
      setLoadError('Set VITE_R2_WORKER_URL to enable NID document previews.')
      return
    }
    setDownloadingId(investor.id)
    setLoadError('')
    try {
      const { data: { session } } = await supabase.auth.getSession()
      if (!session?.access_token) throw new Error('Your session expired. Sign in again.')
      const response = await fetch(`${workerUrl}/investors/${investor.id}/nic`, {
        headers: { Authorization: `Bearer ${session.access_token}` },
      })
      if (!response.ok) {
        const result = await response.json()
        throw new Error(result.error || 'Could not download the NID document')
      }
      const blob = await response.blob()
      const type = blob.type || response.headers.get('Content-Type') || 'application/octet-stream'
      const extension = type === 'application/pdf' ? 'pdf' : type === 'image/jpeg' ? 'jpg' : type === 'image/png' ? 'png' : type === 'image/webp' ? 'webp' : type === 'image/gif' ? 'gif' : 'image'
      setPreview({ url: URL.createObjectURL(blob), type, name: `${investor.first_name}-${investor.last_name}-NID.${extension}` })
    } catch (error) {
      setLoadError(error.message)
    } finally {
      setDownloadingId('')
    }
  }


  function editInvestor(investor) {
    setEditingInvestorId(investor.id)
    setForm({ ...emptyForm, firstName: investor.first_name ?? '', lastName: investor.last_name ?? '',
      contactNumbers: phoneList(investor.contacts, 'investor').length ? phoneList(investor.contacts, 'investor') : [''],
      inheritorName: investor.inheritor_name,
      investmentFacilitator: investor.investment_facilitator || '',
      facilitatorId: investor.facilitator_id || (investor.investment_facilitator ? 'legacy' : ''),
      inheritorContactNumbers: phoneList(investor.contacts, 'inheritor').length ? phoneList(investor.contacts, 'inheritor') : [''] })
    setFormError(''); setModalOpen(true)
  }

  async function deleteNic(investor) {
    if (!workerUrl) throw new Error('The R2 Worker URL is not configured.')
    const { data: { session } } = await supabase.auth.getSession()
    if (!session?.access_token) throw new Error('Your session expired. Sign in again.')
    const response = await fetch(`${workerUrl}/investors/${investor.id}/nic`, { method: 'DELETE', headers: { Authorization: `Bearer ${session.access_token}` } })
    if (!response.ok) { const body = await response.json().catch(() => ({})); throw new Error(body.error || 'Could not delete NID document.') }
  }

  async function deleteInvestor(investor) {
    if (investor.investments.some((item) => item.settlement_project_id)) { setLoadError('Investors with completed project profit or loss entries cannot be deleted.'); return }
    if (!await confirm(`Delete ${investor.first_name} ${investor.last_name} and all investment history?`)) return
    setLoadError(''); setNotice('')
    try {
      if (investor.photo_r2_key) await photoRequest('investors', investor.id, 'DELETE')
      if (investor.nic_r2_key) await deleteNic(investor)
      const { error } = await supabase.from('investors').delete().eq('id', investor.id)
      if (error) throw error
      setExpandedInvestorId(null); await loadInvestors(); setNotice('Investor deleted.')
    } catch (error) { setLoadError(error.message) }
  }

  function editInvestment(investor, item) {
    setInvestmentInvestor(investor); setEditingInvestmentId(item.id); setInvestmentKind(item.kind)
    setInvestmentForm({ amount: String(item.amount), date: item.investment_date || '', note: item.note || '' })
    setInvestmentError('')
  }

  async function deleteInvestment(investor, item) {
    if (!await confirm(`Delete this ${item.kind === 'withdrawal' ? 'withdrawal' : 'investment'}?`)) return
    const balanceAfter = investor.investments.reduce((sum, entry) => entry.id === item.id ? sum : sum + (entry.kind === 'withdrawal' ? -1 : 1) * Number(entry.amount), 0)
    if (balanceAfter < 0) { setLoadError('Deleting this investment would make the balance negative.'); return }
    const { error } = await supabase.from('investments').delete().eq('id', item.id)
    if (error) setLoadError(error.message)
    else { await loadInvestors(); setNotice('Investment record deleted.') }
  }

  async function saveInvestment(event) {
    event.preventDefault()
    const amount = investmentForm.amount === '' ? null : Number(investmentForm.amount)
    if ((amount !== null && (!Number.isFinite(amount) || amount <= 0)) || (investmentKind === 'withdrawal' && (amount === null || !investmentForm.date))) {
      setInvestmentError(investmentKind === 'withdrawal' ? 'Enter an amount greater than zero and a date to withdraw.' : 'Enter an amount greater than zero when provided.')
      return
    }
    if (editingInvestmentId) {
      const balanceAfter = investmentInvestor.investments.reduce((sum, entry) => sum + (entry.kind === 'withdrawal' ? -1 : 1) * (entry.id === editingInvestmentId ? amount : Number(entry.amount)), 0)
      if (balanceAfter < 0) { setInvestmentError('This change would make the investment balance negative.'); return }
    }
    const previous = investmentInvestor.investments.find((item) => item.id === editingInvestmentId)
    const previousCash = previous && !previous.settlement_project_id ? (previous.kind === 'withdrawal' ? -1 : 1) * Number(previous.amount) : 0
    const cashChange = (investmentKind === 'withdrawal' ? -1 : 1) * Number(amount || 0) - previousCash
    if (cashChange < 0 && (cash === null || cash + cashChange < 0)) {
      setInvestmentError('This transaction exceeds the existing cash. Refresh the page or add funds.')
      return
    }
    setInvestmentSaving(true)
    setInvestmentError('')
    const { data, error } = editingInvestmentId
      ? await supabase.from('investments').update({ amount, investment_date: investmentForm.date, note: investmentForm.note.trim() }).eq('id', editingInvestmentId).select('id, investor_id, amount, investment_date, note, kind, created_at, settlement_project_id').single()
      : investmentKind === 'withdrawal'
      ? await supabase.rpc('withdraw_investment', { p_investor_id: investmentInvestor.id, p_amount: amount, p_date: investmentForm.date, p_note: investmentForm.note.trim() })
      : await supabase.from('investments').insert({
        investor_id: investmentInvestor.id,
        amount,
        investment_date: investmentForm.date || null,
        note: investmentForm.note.trim(),
      }).select('id, investor_id, amount, investment_date, note, kind, created_at, settlement_project_id').single()
    if (error) {
      setInvestmentError(error.message)
      setInvestmentSaving(false)
      return
    }
    const investor = investmentInvestor
    const wasEditing = Boolean(editingInvestmentId)
    setEditingInvestmentId(null)
    setInvestmentInvestor(null)
    setInvestmentSaving(false)
    await loadInvestors()
    setNotice(wasEditing ? 'Investment record updated.' : `${investmentKind === 'withdrawal' ? 'Withdrawal' : 'Investment'} recorded${amount === null ? '.' : '. Your PDF receipt is downloading.'}`)
    try { if (!wasEditing && amount !== null) await downloadReceipt(investor, data) }
    catch (receiptError) { setLoadError(`Investment saved, but receipt download failed: ${receiptError.message}`) }
  }

  async function getReport(investor) {
    try { await downloadInvestorReport(investor) }
    catch (error) { setLoadError(`Report download failed: ${error.message}`) }
  }

  async function getReceipt(investor, investment, format) {
    try { await downloadReceipt(investor, investment, format) }
    catch (error) { setLoadError(`Receipt download failed: ${error.message}`) }
  }

  function closeModal() {
    if (!saving) {
      setModalOpen(false)
      setFormError('')
    }
  }

  return (
    <section className="investors-page" aria-label="Investors">
      <header className="investors-header">
        <div>
          <p className="investors-eyebrow">ASMA AFGHAN</p>
          <h1>Investors</h1>
          <p className="investors-subtitle">Investor records and inheritance contacts.</p>
        </div>
        <button className="add-investor-button" onClick={() => { setEditingInvestorId(null); setForm(emptyForm); setModalOpen(true); setNotice('') }}>
          <span aria-hidden="true">+</span> Add investor
        </button>
      </header>


      {loadError && <div className="investors-alert" role="alert">{loadError}</div>}

      {!loading && <>
        <div className="investor-overview investor-cash-overview" aria-label="Investment overview">
          <div><span>Cash</span><strong>{balanceAmount(pool?.cash)}</strong></div>
          <div><span>Invested balance</span><strong>{balanceAmount(pool?.invested)}</strong></div>
          <div><span>Total invested balance</span><strong>{formatAmount(pool?.total ?? overall.balance)}</strong></div>
        </div>
        <p className="profit-help">Total invested balance = cash + invested balance. Expenses move investor cash into projects; returned principal moves it back. Completed project profit or loss updates the total. Investor shares use investment amounts and time; open project shares are estimates until submission.</p>
        {poolError && <div className="investors-alert" role="alert">{poolError}</div>}
        {!!pool?.unavailableProjects.length && <p className="investors-alert" role="status">Individual cash and invested balances are unavailable because project shares are missing: {pool.unavailableProjects.join(', ')}. Check project start dates and investor share history on the Profit & loss page.</p>}
        {pool?.unallocated > 0 && <p className="investors-alert" role="status">{formatAmount(pool.unallocated)} of project principal has no recorded investor share. Individual cash and invested balances are unavailable until the project funding history is resolved.</p>}
      </>}

      <div className="investor-list-heading"><h2>Investors</h2><span>{visibleInvestors.length} {visibleInvestors.length === 1 ? 'person' : 'people'}</span><label className="investor-search"><span className="sr-only">Search investors</span><input type="search" value={investorQuery} onChange={(event) => setInvestorQuery(event.target.value)} placeholder="Search investors" /></label></div>
      {loading ? <div className="investors-state"><span className="loader" /></div> : investors.length === 0 ? (
        <div className="investors-empty">
          <div className="empty-icon" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M4 19.5V8.7L12 4l8 4.7v10.8M8.5 19.5v-6h7v6M2.8 9.2 12 3.8l9.2 5.4" /></svg></div>
          <h2>No investors yet</h2>
          <p>Add an investor to start your register.</p>
          <button className="add-investor-button secondary" onClick={() => setModalOpen(true)}>Add first investor</button>
        </div>
      ) : visibleInvestors.length === 0 ? (
        <div className="investors-empty investor-search-empty"><h2>No matching investors</h2><p>Try another name.</p></div>
      ) : (
        <div className="investor-cards">
          {visibleInvestors.map((investor) => {
            const investorPhones = phoneList(investor.contacts, 'investor')
            const inheritorPhones = phoneList(investor.contacts, 'inheritor')
            const totals = investmentTotals(investor.investments)
            const balances = poolRows.get(investor.id)
            const expanded = expandedInvestorId === investor.id
            return (
              <ProfilePhoto key={investor.id} kind="investors" person={investor} onChanged={loadInvestors}>{({ portrait, controls }) => <article className="investor-card">
                <div className="investor-card-top">
                  {portrait}
                  <div className="investor-name"><h2>{investor.first_name} {investor.last_name}</h2><span>Investor</span></div>

                </div>
                <div className="investor-summary"><div><span>Cash</span><strong>{balanceAmount(balances?.cash)}</strong></div><div><span>Invested balance</span><strong>{balanceAmount(balances?.invested)}</strong></div><div><span>Total invested balance</span><strong>{formatAmount(balances?.total ?? totals.balance)}</strong></div></div>
                <CardActions><CardActionGroup label="Record"><button type="button" className="investor-expand" aria-expanded={expanded} onClick={() => setExpandedInvestorId(expanded ? null : investor.id)}>{expanded ? 'Hide details' : 'View details'} <span aria-hidden="true">{expanded ? '⌃' : '⌄'}</span></button><button type="button" onClick={() => editInvestor(investor)}>Edit investor</button><button type="button" className="record-delete" onClick={() => deleteInvestor(investor)}>Delete investor</button></CardActionGroup><CardActionGroup label="NID document">{investor.nic_r2_key ? <button className="nic-button" onClick={() => previewNic(investor)} disabled={downloadingId === investor.id}>
                    <svg viewBox="0 0 20 20" aria-hidden="true"><path d="M10 2.5v10m0 0 3.5-3.5M10 12.5 6.5 9M3 14v3h14v-3" /></svg>
                    {downloadingId === investor.id ? 'Loading…' : 'View NID'}
                  </button> : <label className="nic-button nic-upload-button">
                    {uploadingId === investor.id ? 'Uploading…' : 'Attach NID'}
                    <input aria-label={`Attach NID for ${investor.first_name} ${investor.last_name}`} type="file" accept="application/pdf,image/*,.pdf" disabled={uploadingId === investor.id} onChange={(event) => attachNic(investor, event)} />
                  </label>}{investor.nic_r2_key && <button type="button" className="record-delete" onClick={async () => { if (!await confirm("Delete this NID document?")) return; try { await deleteNic(investor); await loadInvestors(); setNotice("NID document deleted.") } catch (error) { setLoadError(error.message) } }}>Delete NID</button>}</CardActionGroup><CardActionGroup label="Profile photo">{controls}</CardActionGroup></CardActions>
                {expanded && <div className="investor-expanded"><div className="investor-details">
                  <div><span className="detail-label">Contact numbers</span><p>{displayPhones(investorPhones)}</p></div>
                  <div><span className="detail-label">Investment facilitator</span><p>{investor.facilitator_id ? facilitators.filter((person) => person.id === investor.facilitator_id).map((person) => `${person.first_name} ${person.last_name}`).join('') || investor.investment_facilitator : investor.investment_facilitator || '—'}</p></div>
                  <div><span className="detail-label">Inheritor</span><p>{investor.inheritor_name}</p></div>
                  <div><span className="detail-label">Inheritor numbers</span><p>{displayPhones(inheritorPhones)}</p></div>
                </div>
                <div className="investment-section"><p className="profit-help">Added: {formatAmount(totals.added)} · Withdrawn: {formatAmount(totals.withdrawn)}</p><p className="profit-help">Project profit credited: {formatAmount(totals.profit)} · Project loss deducted: {formatAmount(totals.loss)}. Completed project entries are permanent.</p>
                  <div className="investment-heading"><div><h3>Investment history</h3><p>{investor.investments.length} {investor.investments.length === 1 ? 'transaction' : 'transactions'}</p></div><div className="investment-buttons"><button className="cancel-button" onClick={() => getReport(investor)}>Download report PDF</button><button className="add-investor-button" onClick={() => { setEditingInvestmentId(null); setInvestmentKind('deposit'); setInvestmentInvestor(investor); setInvestmentError(''); setInvestmentForm({ amount: '', date: '', note: '' }) }}>+ Add investment</button><button className="cancel-button" onClick={() => { setEditingInvestmentId(null); setInvestmentKind('withdrawal'); setInvestmentInvestor(investor); setInvestmentError(''); setInvestmentForm({ amount: '', date: '', note: '' }) }} disabled={totals.balance <= 0}>Take investment</button></div></div>
                  {investor.investments.length === 0 ? <p className="investment-empty">No investments recorded yet.</p> : <div className="investment-list">{investor.investments.map((item) => <div className="investment-row" key={item.id}><div><strong>{investmentLabel(item)}: {Number(item.amount).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}</strong><span>{item.investment_date}</span>{item.note && <p>{item.note}</p>}</div><div className="receipt-actions"><button onClick={() => getReceipt(investor, item, 'pdf')}>PDF receipt</button><button onClick={() => getReceipt(investor, item, 'jpg')}>JPG receipt</button><button disabled={Boolean(item.settlement_project_id)} onClick={() => editInvestment(investor, item)}>Edit</button><button className="record-delete" disabled={Boolean(item.settlement_project_id)} onClick={() => deleteInvestment(investor, item)}>Delete</button></div></div>)}</div>}
                </div></div>}
              </article>}</ProfilePhoto>
            )
          })}
        </div>
      )}

      <DocumentPreview preview={preview} onClose={closePreview} />
      {investmentInvestor && <div className="modal-backdrop" onMouseDown={(event) => { if (event.target === event.currentTarget && !investmentSaving) setInvestmentInvestor(null) }}><section className="investor-modal" role="dialog" aria-modal="true" aria-labelledby="investment-modal-title"><header className="modal-header"><div><p className="investors-eyebrow">INVESTMENT</p><h2 id="investment-modal-title">{editingInvestmentId ? 'Edit investment for' : investmentKind === 'withdrawal' ? 'Take investment from' : 'Add investment for'} {investmentInvestor.first_name} {investmentInvestor.last_name}</h2></div><button className="modal-close" onClick={() => setInvestmentInvestor(null)} disabled={investmentSaving} aria-label="Close">×</button></header><form className="investor-form" onSubmit={saveInvestment}><p>Existing cash: <strong>{cash === null ? 'Unavailable' : formatAmount(cash)}</strong>. Withdrawals cannot exceed available cash or the investor’s balance.</p><div className="form-two-col"><label>{investmentKind === 'withdrawal' ? 'Amount to take' : 'Amount of investment'}<input type="number" min="0.01" step="0.01" value={investmentForm.amount} onChange={(event) => setInvestmentForm((current) => ({ ...current, amount: event.target.value }))} autoFocus /></label><label>{investmentKind === 'withdrawal' ? 'Date taken' : 'Date of investment'}<input type="date" value={investmentForm.date} onChange={(event) => setInvestmentForm((current) => ({ ...current, date: event.target.value }))} /></label></div><label className="full-label investment-note-label">Note<textarea value={investmentForm.note} onChange={(event) => setInvestmentForm((current) => ({ ...current, note: event.target.value }))} rows="4" /></label>{investmentError && <p className="error-message form-error" role="alert">{investmentError}</p>}<footer className="modal-actions"><button type="button" className="cancel-button" onClick={() => setInvestmentInvestor(null)} disabled={investmentSaving}>Cancel</button><button type="submit" className="add-investor-button" disabled={investmentSaving}>{investmentSaving ? 'Saving…' : editingInvestmentId ? 'Save changes' : 'Save and download PDF receipt'}</button></footer></form></section></div>}

      {modalOpen && <div className="modal-backdrop" onMouseDown={(event) => { if (event.target === event.currentTarget) closeModal() }}>
        <section className="investor-modal" role="dialog" aria-modal="true" aria-labelledby="investor-modal-title">
          <header className="modal-header"><div><p className="investors-eyebrow">INVESTOR REGISTER</p><h2 id="investor-modal-title">{editingInvestorId ? 'Edit investor' : 'Add investor'}</h2></div><button className="modal-close" onClick={closeModal} aria-label="Close" disabled={saving}>×</button></header>
          <form className="investor-form" onSubmit={handleSubmit}>
            <div className="form-section-title">Investor details</div>
            <div className="form-two-col">
              <label>First name<input value={form.firstName} onChange={(event) => updateField('firstName', event.target.value)} autoFocus /></label>
              <label>Last name<input value={form.lastName} onChange={(event) => updateField('lastName', event.target.value)} /></label>
            </div>
            <label className="full-label">Investment facilitator (optional)<select value={form.facilitatorId} onChange={(event) => updateField('facilitatorId', event.target.value)}><option value="">No facilitator</option>{editingInvestorId && form.investmentFacilitator && !investors.find((person) => person.id === editingInvestorId)?.facilitator_id && <option value="legacy">{form.investmentFacilitator} (existing name, not linked)</option>}{facilitators.map((person) => <option key={person.id} value={person.id}>{person.first_name} {person.last_name} · {person.phone_number}</option>)}</select><small>Add facilitator records on the Remuneration page. Select one to include this investor’s investments in their totals.</small></label>
            <div className="dynamic-field-group">
              <div className="dynamic-field-heading"><span>Contact numbers</span><button type="button" onClick={() => addPhone('contactNumbers')}>+ Add number</button></div>
              {form.contactNumbers.map((phone, index) => <div className="phone-input-row" key={`investor-phone-${index}`}>
                <input type="tel" value={phone} onChange={(event) => updatePhone('contactNumbers', index, event.target.value)} placeholder="Phone number" aria-label={`Investor contact number ${index + 1}`} />
                {form.contactNumbers.length > 1 && <button type="button" onClick={() => removePhone('contactNumbers', index)} aria-label={`Remove investor number ${index + 1}`}>×</button>}
              </div>)}
            </div>
            <div className="form-section-title inheritor-section-title">Inheritor details</div>
            <label className="full-label">Inheritor name<input value={form.inheritorName} onChange={(event) => updateField('inheritorName', event.target.value)} /></label>
            <div className="dynamic-field-group">
              <div className="dynamic-field-heading"><span>Inheritor contact numbers</span><button type="button" onClick={() => addPhone('inheritorContactNumbers')}>+ Add number</button></div>
              {form.inheritorContactNumbers.map((phone, index) => <div className="phone-input-row" key={`inheritor-phone-${index}`}>
                <input type="tel" value={phone} onChange={(event) => updatePhone('inheritorContactNumbers', index, event.target.value)} placeholder="Phone number" aria-label={`Inheritor contact number ${index + 1}`} />
                {form.inheritorContactNumbers.length > 1 && <button type="button" onClick={() => removePhone('inheritorContactNumbers', index)} aria-label={`Remove inheritor number ${index + 1}`}>×</button>}
              </div>)}
            </div>
            {!editingInvestorId && <div className="form-section-title inheritor-section-title">Initial investment</div>}
            {!editingInvestorId && <div className="form-two-col"><label>Amount of investment<input type="number" min="0.01" step="0.01" value={form.initialAmount} onChange={(event) => updateField('initialAmount', event.target.value)} /></label><label>Date of investment<input type="date" value={form.initialDate} onChange={(event) => updateField('initialDate', event.target.value)} /></label></div>}
            {!editingInvestorId && <label className="full-label investment-note-label">Investment note<textarea rows="3" value={form.initialNote} onChange={(event) => updateField('initialNote', event.target.value)} /></label>}
            {(!editingInvestorId || !investors.find((item) => item.id === editingInvestorId)?.nic_r2_key) && <div className="nic-upload-section">
              <div><span className="form-section-title">NID document</span><p>Attach a PDF or image of the NID. Maximum 10 MB.</p></div>
              <label className="file-picker">{form.nicFile ? <span>{form.nicFile.name}</span> : <span>Choose PDF or image</span>}<input type="file" accept="application/pdf,image/*,.pdf" onChange={(event) => {
                const file = event.target.files?.[0] ?? null
                if (file && file.size > 10 * 1024 * 1024) {
                  setFormError('File must be 10 MB or smaller.')
                  event.target.value = ''
                  return
                }
                setFormError('')
                updateField('nicFile', file)
              }} /></label>
            </div>}
            {formError && <p className="error-message form-error" role="alert">{formError}</p>}
            <footer className="modal-actions"><button type="button" className="cancel-button" onClick={closeModal} disabled={saving}>Cancel</button><button type="submit" className="add-investor-button" disabled={saving}>{saving ? 'Saving…' : editingInvestorId ? 'Save changes' : 'Save investor'}</button></footer>
          </form>
        </section>
      </div>}
    </section>
  )
}

export default InvestorsPage
