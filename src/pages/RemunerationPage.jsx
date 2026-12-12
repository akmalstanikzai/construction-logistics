import { useFeedbackState } from '../lib/feedback'
import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { Register } from './PeoplePage'
import RemunerationDistribution from '../components/RemunerationDistribution'

const money = (value) => Number(value).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })

const sections = [
  ['overview', 'Overview'],
  ['percentages', 'Percentages'],
  ['payments', 'Make payment'],
  ['history', 'Payment history'],
  ['projects', 'Project earnings'],
  ['facilitators', 'Facilitators'],
]
const distributionSections = ['overview', 'percentages', 'payments', 'history']

export default function RemunerationPage() {
  const [activeSection, setActiveSection] = useState('overview')
  const [totals, setTotals] = useState([])
  const [projects, setProjects] = useState([])
  const [balance, setBalance] = useState(null)
  const [error, setError] = useFeedbackState('error')
  const [loading, setLoading] = useState(true)
  const load = useCallback(async () => {
    const [investments, remuneration, total] = await Promise.all([
      supabase.rpc('facilitator_investment_totals'),
      supabase.from('project_remuneration').select('project_id, investor_remuneration, company_remuneration, completed_at, projects(name, code_number, project_base)').order('completed_at', { ascending: false }).limit(100),
      supabase.rpc('remuneration_balance'),
    ])
    const failure = investments.error || remuneration.error || total.error
    if (failure) setError(failure.message)
    else { setTotals(investments.data); setProjects(remuneration.data); setBalance(total.data); setError('') }
    setLoading(false)
  }, [setError])
  useEffect(() => {
    // oxlint-disable-next-line react/set-state-in-effect -- Load the server's completed remuneration and investment totals.
    load()
    const timer = window.setInterval(load, 30000)
    window.addEventListener('focus', load)
    window.addEventListener('cash-changed', load)
    return () => {
      window.clearInterval(timer)
      window.removeEventListener('focus', load)
      window.removeEventListener('cash-changed', load)
    }
  }, [load])
  return <div className="investors-page remuneration-page">
    <header className="investors-header"><div><p className="investors-eyebrow">ASMA AFGHAN</p><h1>Remuneration</h1><p className="investors-subtitle">Choose an operation to view balances, manage percentages, or record a payment.</p></div></header>
    <nav className="remuneration-navigation" aria-label="Remuneration operations">
      {sections.map(([key, label]) => <button type="button" key={key} aria-pressed={activeSection === key} onClick={() => setActiveSection(key)}>{label}</button>)}
    </nav>
    {error && <div className="investors-alert" role="alert">{error}</div>}
    <div hidden={!distributionSections.includes(activeSection)}>
      <RemunerationDistribution facilitatorTotals={totals} view={distributionSections.includes(activeSection) ? activeSection : 'overview'} />
    </div>
    {activeSection === 'overview' && <section className="remuneration-panel" aria-labelledby="remuneration-sources-title">
      <header className="remuneration-operation-header"><div><p className="expense-step">View earnings</p><h2 id="remuneration-sources-title">Where remuneration came from</h2><p className="profit-help">Amounts are saved once when each project is completed.</p></div></header>
      {loading ? <p role="status">Loading remuneration sources…</p> : !error && <div className="remuneration-overview remuneration-sources"><div><span>Investor-side remuneration</span><strong>{money(balance?.investor_remuneration || 0)}</strong></div><div><span>Manager-side remuneration</span><strong>{money(balance?.company_remuneration || 0)}</strong></div></div>}
    </section>}
    {activeSection === 'projects' && <section className="remuneration-panel" aria-labelledby="remuneration-projects-title">
      <header className="remuneration-operation-header"><div><p className="expense-step">View records</p><h2 id="remuneration-projects-title">Project earnings</h2><p className="profit-help">Review remuneration saved from each completed project. These are earned amounts before recipient payments.</p></div></header>
      {loading ? <p role="status">Loading project earnings…</p> : !error && <>
      <div className="remuneration-projects">{Number(balance?.project_count) > projects.length && <p className="profit-help">Showing the latest {projects.length} of {balance.project_count} completed projects. The balances include every settled project.</p>}{projects.length ? <div className="musharekah-table-wrap"><table className="musharekah-table"><caption className="sr-only">Remuneration earned from each completed project</caption><thead><tr><th scope="col">Project</th><th scope="col">Investor-side</th><th scope="col">Manager-side</th><th scope="col">Total</th></tr></thead><tbody>{projects.map((row) => <tr key={row.project_id}><th scope="row">{row.projects?.name || row.projects?.code_number || 'Project'}<small>{row.projects?.project_base}</small></th><td>{money(row.investor_remuneration)}</td><td>{money(row.company_remuneration)}</td><td>{money((Math.round(Number(row.investor_remuneration) * 100) + Math.round(Number(row.company_remuneration) * 100)) / 100)}</td></tr>)}</tbody></table></div> : <p className="investment-empty">Remuneration will appear here when a project is completed.</p>}</div>
      </>}
    </section>}
    {activeSection === 'facilitators' && <section className="remuneration-panel"><Register kind="facilitators" title="Facilitator records" embedded summary={<p className="profit-help">Add or edit facilitator contact and inheritance details here. To record a remuneration payment, choose Make payment. Current investment balance includes deposits, withdrawals, and posted project profit or loss from currently linked investors and determines new remuneration shares. Link investors on the Investors page.</p>} onChanged={load} renderDetails={(person) => {
    const values = totals.find((item) => item.facilitator_id === person.id)
    return <div className="facilitator-totals"><div><span>Investors introduced</span><strong>{values ? values.investor_count : '—'}</strong></div><div><span>Investment brought</span><strong>{values ? money(values.investment_brought) : '—'}</strong></div><div><span>Investment withdrawn</span><strong>{values ? money(values.withdrawn) : '—'}</strong></div><div><span>Current investment balance</span><strong>{values ? money(values.investment_balance) : '—'}</strong></div></div>
  }} /></section>}
  </div>
}
