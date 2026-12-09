import { useCallback, useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { ConfirmationContext } from '../lib/confirmation'
import './ConfirmationProvider.css'

function ConfirmationDialog({ request, finish }) {
  const dialog = useRef(null)
  const cancel = useRef(null)
  useEffect(() => {
    const element = dialog.current
    element.showModal()
    cancel.current.focus()
    return () => element.close()
  }, [])

  function respond(approved) {
    dialog.current.close()
    finish(approved)
  }

  return createPortal(<dialog ref={dialog} className="confirmation-dialog"
    aria-labelledby="confirmation-title" aria-describedby="confirmation-message"
    onCancel={event => { event.preventDefault(); respond(false) }}
    onClick={event => { if (event.target === event.currentTarget) respond(false) }}>
    <div className="confirmation-content">
      <span className="confirmation-icon" aria-hidden="true">!</span>
      <h2 id="confirmation-title">{request.title || 'Delete record?'}</h2>
      <p id="confirmation-message">{request.message}</p>
      <p className="confirmation-hint">Please confirm before continuing.</p>
      <div className="confirmation-actions">
        <button ref={cancel} type="button" className="confirmation-cancel" onClick={() => respond(false)}>Cancel</button>
        <button type="button" className="confirmation-delete" onClick={() => respond(true)}>{request.confirmLabel || 'Delete'}</button>
      </div>
    </div>
  </dialog>, document.body)
}

export default function ConfirmationProvider({ children }) {
  const [request, setRequest] = useState(null)
  const pending = useRef(null)
  const confirm = useCallback((message, options = {}) => {
    // Ignore repeated clicks while a confirmation is already waiting.
    if (pending.current) return Promise.resolve(false)
    return new Promise(resolve => {
      pending.current = resolve
      setRequest({ ...options, message })
    })
  }, [])
  const finish = useCallback(approved => {
    const resolve = pending.current
    pending.current = null
    setRequest(null)
    resolve?.(approved)
  }, [])
  useEffect(() => () => {
    pending.current?.(false)
    pending.current = null
  }, [])

  return <ConfirmationContext.Provider value={confirm}>
    {children}
    {request && <ConfirmationDialog request={request} finish={finish} />}
  </ConfirmationContext.Provider>
}
