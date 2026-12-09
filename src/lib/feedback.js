import { createContext, useCallback, useContext, useState } from 'react'

export const FeedbackContext = createContext(null)

export function useFeedback() {
  const notify = useContext(FeedbackContext)
  if (!notify) throw new Error('FeedbackProvider is required.')
  return notify
}

// Keep inline form feedback while also showing every new result in a popup.
// Notify from the setter, so identical messages on later attempts still appear.
export function useFeedbackState(type = 'error') {
  const [message, setMessage] = useState('')
  const notify = useFeedback()
  const update = useCallback((value) => {
    setMessage(value)
    if (value) notify(value, type)
  }, [notify, type])
  return [message, update]
}
