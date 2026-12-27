import type { Register } from 'claude-code'

/** How close together the two Esc presses must be, in milliseconds. */
const WINDOW_MS = 800

export const register: Register = on => {
  let runningTurn: string | undefined
  let lastEscAt = -Infinity

  // Subagents' turns carry an agentId; only the main conversation counts.
  on('turn.start', ($, e, next) => {
    if (e.agentId === undefined) {
      runningTurn = e.turnId
      lastEscAt = -Infinity
    }
    return next(e)
  })

  on('turn.complete', ($, e, next) => {
    if (e.agentId === undefined && e.turnId === runningTurn) runningTurn = undefined
    return next(e)
  })

  on('ui.key', { component: 'Prompt', key: 'escape' }, ($, e, next) => {
    // Idle, or Esc means something else here (closing a menu): leave it alone.
    if (runningTurn === undefined || (e.action !== undefined && e.action !== 'chat:cancel')) return next(e)

    const now = Date.now()
    if (now - lastEscAt <= WINDOW_MS) {
      lastEscAt = -Infinity
      $.ui.status(undefined)
      return next(e)
    }

    lastEscAt = now
    $.ui.status('Press Esc again to interrupt')
    $.clock.after(WINDOW_MS, () => {
      if (lastEscAt === now || lastEscAt === -Infinity) $.ui.status(undefined)
    })
    return {}
  })
}
