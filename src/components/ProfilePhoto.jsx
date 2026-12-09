import { useConfirmation } from '../lib/confirmation'
import { useFeedbackState } from '../lib/feedback'
import { useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { photoRequest } from '../lib/profilePhoto'


export default function ProfilePhoto({ kind, person, onChanged, children }) {
  const confirm = useConfirmation()
  const [url, setUrl] = useState('')
  const [previewUrl, setPreviewUrl] = useState('')
  const dialogRef = useRef(null)
  useEffect(() => {
    const dialog = dialogRef.current
    if (!previewUrl) return undefined
    dialog.showModal()
    const previousOverflow = document.body.style.overflow
    document.body.style.overflow = 'hidden'
    return () => {
      dialog.close()
      document.body.style.overflow = previousOverflow
    }
  }, [previewUrl])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useFeedbackState('error')
  const [, setNotice] = useFeedbackState('success')
  useEffect(() => {
    let active = true
    let objectUrl
    // oxlint-disable-next-line react/set-state-in-effect -- Reset the previous person's private blob before loading.
    setUrl('')
    // oxlint-disable-next-line react/set-state-in-effect -- Reset errors when the record changes.
    setError('')
    if (person.photo_r2_key) photoRequest(kind, person.id, 'GET').then(response => response.blob()).then(blob => {
      if (active) { objectUrl = URL.createObjectURL(blob); setUrl(objectUrl) }
    }).catch(failure => { if (active) setError(failure.message) })
    return () => { active = false; if (objectUrl) URL.revokeObjectURL(objectUrl) }
  }, [kind, person.id, person.photo_r2_key, setError])
  async function change(file) {
    if (!file && !await confirm(`Remove the profile photo for ${person.first_name} ${person.last_name}?`, { title: 'Remove photo?', confirmLabel: 'Remove' })) return
    setBusy(true); setError('')
    try {
      if (file && (!['image/jpeg', 'image/png', 'image/webp'].includes(file.type) || !file.size || file.size > 5 * 1024 * 1024)) throw new Error('Choose a JPEG, PNG, or WebP photo up to 5 MB.')
      await photoRequest(kind, person.id, file ? 'POST' : 'DELETE', file)
      await onChanged()
      setNotice(file ? 'Profile photo saved.' : 'Profile photo removed.')
    } catch (failure) { setError(failure.message) }
    finally { setBusy(false) }
  }
  const portrait = <div className="profile-photo-control">
    {url ? <button type="button" className="investor-avatar profile-photo-open" aria-label={`View large profile photo of ${person.first_name} ${person.last_name}`} aria-haspopup="dialog" onClick={() => setPreviewUrl(url)}><img src={url} alt={`${person.first_name} ${person.last_name}`} width="76" height="76" onError={() => { setUrl(''); setError('Photo could not be displayed.') }} /></button> : <div className="investor-avatar"><span aria-label="No profile photo">{`${person.first_name?.[0] || ''}${person.last_name?.[0] || ''}` || '?'}</span></div>}
    {createPortal(<dialog ref={dialogRef} className="profile-photo-dialog" aria-label={`Profile photo of ${person.first_name} ${person.last_name}`} onCancel={() => setPreviewUrl('')} onClose={() => setPreviewUrl('')} onClick={event => { if (event.target === event.currentTarget) setPreviewUrl('') }}>
      <section className="profile-photo-preview">
        <header className="document-preview-header"><h2>{person.first_name} {person.last_name}</h2><button type="button" className="modal-close" aria-label="Close photo preview" onClick={() => setPreviewUrl('')}>×</button></header>
        {previewUrl && <img src={previewUrl} alt={`${person.first_name} ${person.last_name}`} />}
      </section>
    </dialog>, document.body)}
  </div>
  const controls = <div className="profile-photo-actions">
    <label className={`profile-photo-picker${busy ? ' is-disabled' : ''}`}>{busy ? 'Saving…' : person.photo_r2_key ? 'Change photo' : 'Add photo'}<input aria-label={`Profile photo for ${person.first_name} ${person.last_name} (JPEG, PNG, WebP, up to 5 MB)`} type="file" accept="image/jpeg,image/png,image/webp" disabled={busy} onChange={event => { const file = event.target.files?.[0]; event.target.value = ''; if (file) change(file) }} /></label>
    {person.photo_r2_key && <button type="button" className="profile-photo-remove" disabled={busy} onClick={() => change(null)}>Remove photo</button>}
    {error && <small role="alert">{error}</small>}
  </div>
  return children ? children({ portrait, controls }) : <>{portrait}{controls}</>
}
