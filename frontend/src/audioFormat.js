// "3:07" / "1:02:09"
export function formatTime(seconds) {
  const s = Math.max(0, Math.floor(seconds || 0))
  const two = (n) => String(n).padStart(2, '0')
  return s >= 3600 ? `${Math.floor(s / 3600)}:${two(Math.floor(s / 60) % 60)}:${two(s % 60)}` : `${Math.floor(s / 60)}:${two(s % 60)}`
}

const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`

// The message after "Add to playlist": { found, added } from addToPlaylist(), and the playlist's name.
export function playlistAddedMessage({ found, added }, name) {
  const list = `“${name}”`
  if (!added) return found === 1 ? `Already in ${list}` : `Those are all in ${list} already`
  const already = found - added
  return `Added ${plural(added, 'file')} to ${list}${already ? ` (${already} already in it)` : ''}`
}

// "Repeat: off" etc., and the mode the repeat button switches to.
export const REPEAT_LABELS = { off: 'Repeat: off', all: 'Repeat: the whole playlist', one: 'Repeat: this file' }
export const NEXT_REPEAT = { off: 'all', all: 'one', one: 'off' }
export const REPEAT_MESSAGES = { off: 'Repeat off', all: 'Repeating the playlist', one: 'Repeating the same file' }
