import { useState } from 'react'
import { supabase } from '../supabase'
import { useConfirmation } from '../lib/confirmation'
import { useFeedbackState } from '../lib/feedback'

export default function SettingsPage() {
  const confirm = useConfirmation()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useFeedbackState('error')
  const [, setNotice] = useFeedbackState('success')

  async function eraseData() {
    if (busy) return
    setBusy(true)
    setError('')
    try {
      const approved = await confirm(
        'Permanently erase all investors, facilitators, partners, Muzaribs, projects, investments, expenses, payments, and remuneration records for everyone? Cash and remuneration percentages will also reset. Login accounts will remain. This cannot be undone.',
        { title: 'Erase all system data?', confirmLabel: 'Erase all data' },
      )
      if (!approved) return
      const { error: resetError } = await supabase.rpc('reset_development_data', { p_confirmation: 'ERASE ALL DATA' })
      if (resetError) throw resetError
      window.dispatchEvent(new Event('cash-changed'))
      setNotice('All system data erased. You can start adding fresh development data.')
    } catch (failure) {
      setError(failure.message)
    } finally {
      setBusy(false)
    }
  }

  return <section className="investors-page settings-page" aria-label="Settings">
    <header className="investors-header"><div><p className="investors-eyebrow">ASMA AFGHAN</p><h1>Settings</h1><p className="investors-subtitle">Manage your development system.</p></div></header>
    {error && <div className="investors-alert" role="alert">{error}</div>}
    <section className="settings-panel" aria-labelledby="settings-reset-title" aria-busy={busy}>
      <h2 id="settings-reset-title">Reset development data</h2>
      <p>Erase all application records and reset balances and remuneration percentages to start fresh. This affects everyone using the system.</p>
      <p>Login accounts and database structure remain. Files stored outside the database are not deleted.</p>
      <button type="button" className="settings-reset-button" disabled={busy} onClick={eraseData}>{busy ? 'Please wait…' : 'Erase all system data'}</button>
    </section>
  </section>
}
