import { useFeedbackState } from '../lib/feedback'
import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { Register } from './PeoplePage'
import RemunerationDistribution from '../components/RemunerationDistribution'

const money = (value) => Number(value).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })

export default function RemunerationPage() {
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
  }, [load])
  const summary = <>
    <p className="profit-help">Investment brought counts deposits from currently linked investors. Link existing investors to a saved facilitator on the Investors page to include them here.</p>
    {error && <div className="investors-alert" role="alert">{error}</div>}
    {loading ? <p role="status">Loading remuneration…</p> : !error && <>
      <div className="remuneration-overview" aria-label="Remuneration balances"><div><span>Investor-side remuneration</span><strong>{money(balance?.investor_remuneration || 0)}</strong></div><div><span>Company-side remuneration</span><strong>{money(balance?.company_remuneration || 0)}</strong></div><div><span>Total remuneration earned</span><strong>{money(balance?.total || 0)}</strong></div></div>
      <p className="profit-help">Earned from completed projects. Saved distribution percentages determine company and facilitator shares below.</p>
      <RemunerationDistribution facilitatorTotals={totals} />
      <section className="remuneration-projects" aria-label="Remuneration by completed project"><h2>Completed project remuneration</h2>{Number(balance?.project_count) > projects.length && <p className="profit-help">Showing the latest {projects.length} of {balance.project_count} completed projects. The balances include every settled project.</p>}{projects.length ? <div className="musharekah-table-wrap"><table className="musharekah-table"><caption className="sr-only">Remuneration earned from each completed project</caption><thead><tr><th scope="col">Project</th><th scope="col">Investor-side</th><th scope="col">Company-side</th><th scope="col">Total</th></tr></thead><tbody>{projects.map((row) => <tr key={row.project_id}><th scope="row">{row.projects?.name || row.projects?.code_number || 'Project'}<small>{row.projects?.project_base}</small></th><td>{money(row.investor_remuneration)}</td><td>{money(row.company_remuneration)}</td><td>{money((Math.round(Number(row.investor_remuneration) * 100) + Math.round(Number(row.company_remuneration) * 100)) / 100)}</td></tr>)}</tbody></table></div> : <p className="investment-empty">Remuneration will appear here when a project is completed.</p>}</section>
    </>}
  </>
  return <div className="investors-page remuneration-page"><Register kind="facilitators" title="Remuneration" summary={summary} onChanged={load} renderDetails={(person) => {
    const values = totals.find((item) => item.facilitator_id === person.id)
    return <div className="facilitator-totals"><div><span>Investors introduced</span><strong>{values ? values.investor_count : '—'}</strong></div><div><span>Investment brought</span><strong>{values ? money(values.investment_brought) : '—'}</strong></div><div><span>Withdrawn</span><strong>{values ? money(values.withdrawn) : '—'}</strong></div><div><span>Current investment balance</span><strong>{values ? money(values.investment_balance) : '—'}</strong></div></div>
  }} /></div>
}
