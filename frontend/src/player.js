// The audio player and the playlist, shared by the whole page: audio keeps
// playing while you browse, and the bar at the bottom shows what's playing.
//
// Kept in this browser (per account): where you stopped in each audio file,
// the playlists (each with the file you were on in it and its repeat setting),
// which one is playing, and the playback speed.
import { reactive } from 'vue'
import { api, contentUrl, coverUrl } from './api'

export const SPEEDS = [1, 1.25, 1.5, 2]
export const BACK_SECONDS = 10
export const FORWARD_SECONDS = 30
const SAVE_EVERY_MS = 5000
const MIN_RESUME_SECONDS = 5 // positions this close to the start aren't worth resuming from

const storage = {
  get(key) {
    try {
      return localStorage.getItem(key)
    } catch {
      return null
    }
  },
  set(key, value) {
    try {
      if (value == null) localStorage.removeItem(key)
      else localStorage.setItem(key, value)
    } catch {
      // private browsing etc.: works for this visit only
    }
  },
}

function storedSpeed() {
  const speed = Number(storage.get('myfiles-audio-speed'))
  return SPEEDS.includes(speed) ? speed : 1
}

export const player = reactive({
  node: null, // { id, name, size } of the file playing (or paused)
  playing: false,
  loading: false,
  position: 0, // seconds
  duration: 0,
  speed: storedSpeed(),
  error: '',
  resumedFrom: null, // seconds, when playback picked up from a saved position
  // [{ id, name, repeat: 'off' | 'all' | 'one', entries: [{ id, name, size }], current: file id }]
  playlists: [],
  activeId: null, // the playlist playing (or last played)
  missing: false, // the file playing no longer exists (and was removed from the playlists)
})

export const REPEAT_MODES = ['off', 'all', 'one']

// The playlist playing (or last played), or null.
export function activePlaylist() {
  return player.playlists.find((p) => p.id === player.activeId) ?? null
}
const activeEntries = () => activePlaylist()?.entries ?? []

let userId = null
const audio = new Audio()
audio.preload = 'auto'

const posKey = (id) => `myfiles-audio-pos:${userId}:${id}`
const playlistsKey = () => `myfiles-playlists:${userId}`
const oldPlaylistKey = () => `myfiles-playlist:${userId}` // the single playlist of earlier versions

// ------------------------------------------------------------ account

// Called when someone signs in or out: stop, and load that account's playlists.
export function setPlayerUser(user) {
  const id = user?.id ?? null
  if (id === userId) return
  stop()
  userId = id
  player.playlists = []
  player.activeId = null
  if (id == null) return
  try {
    const saved = JSON.parse(storage.get(playlistsKey()) || 'null')
    if (saved) {
      player.playlists = (saved.lists ?? []).map((p) => ({
        id: p.id,
        name: p.name || 'Playlist',
        repeat: REPEAT_MODES.includes(p.repeat) ? p.repeat : 'off',
        entries: p.entries ?? [],
        current: p.current ?? null,
      }))
      player.activeId = saved.active ?? null
    } else {
      // The single playlist of earlier versions becomes one called "Playlist".
      const old = JSON.parse(storage.get(oldPlaylistKey()) || 'null')
      if (old?.entries?.length) {
        const list = { id: newId(), name: 'Playlist', repeat: 'off', entries: old.entries, current: old.current ?? null }
        player.playlists = [list]
        player.activeId = list.id
        savePlaylists()
      }
      storage.set(oldPlaylistKey(), null)
    }
  } catch {
    // unreadable: start again
  }
}

// ------------------------------------------------------------ positions

export function savedPosition(id) {
  const seconds = Number(storage.get(posKey(id)))
  return seconds >= MIN_RESUME_SECONDS ? seconds : null
}

let lastSave = 0

function savePosition() {
  const node = player.node
  // Only once the file playing is loaded (while another loads, the position isn't its).
  if (!node || !userId || player.error || audio.readyState < 1 || audio.ended) return
  lastSave = Date.now()
  const t = audio.currentTime
  storage.set(posKey(node.id), t >= MIN_RESUME_SECONDS ? t.toFixed(1) : null)
}

// Forget where you stopped in these files; one that's loaded goes back to the start too.
// Forget where `ids` were stopped, so they play from the start. The file in the
// player (playing or paused) is left as it is.
export function forgetPositions(ids) {
  for (const id of ids) if (id !== player.node?.id) storage.set(posKey(id), null)
}

// ------------------------------------------------------------ playing

// Whether the file is in the playlist playing (or last played).
export function inPlaylist(id) {
  return activeEntries().some((e) => e.id === id)
}

// The file before / after the one playing in the active playlist; with repeat
// on, the first comes after the last (and the last before the first).
function neighbour(delta, fromId = player.node?.id) {
  const list = activePlaylist()
  if (fromId == null || !list) return null
  const i = list.entries.findIndex((e) => e.id === fromId)
  if (i < 0) return null
  const n = list.entries.length
  if (list.repeat === 'all') return list.entries[(i + delta + n) % n]
  return list.entries[i + delta] ?? null
}
export const nextInPlaylist = () => neighbour(1)
export const previousInPlaylist = () => neighbour(-1)

// The playlist moved on by itself (the next file loads; if it no longer exists, skip it).
let automatic = false

// Play a file, continuing where it was left off. If it's already the current
// file, just make sure it's playing.
export function playFile(node, { auto = false } = {}) {
  if (inPlaylist(node.id)) setCurrent(node.id)
  if (player.node?.id === node.id && !player.error) {
    if (audio.paused) play()
    return
  }
  automatic = auto
  player.missing = false
  savePosition()
  const start = savedPosition(node.id) ?? 0
  player.node = { id: node.id, name: node.name, size: node.size }
  player.error = ''
  player.position = start
  player.duration = 0
  player.resumedFrom = start || null
  player.loading = true
  // "#t=" starts the file at the saved position.
  audio.src = contentUrl(node.id) + (start ? `#t=${start}` : '')
  audio.defaultPlaybackRate = player.speed
  audio.playbackRate = player.speed
  play()
  updateMediaSession()
}

// The playlist has played to the end: its last file finished, and nothing follows (repeat is off).
export function playlistFinished() {
  return !!player.node && audio.ended && inPlaylist(player.node.id) && !nextInPlaylist() && activePlaylist().repeat !== 'one'
}

export function play() {
  if (!player.node) return
  if (playlistFinished() && activePlaylist().entries[0].id !== player.node.id) {
    // Start the playlist again from the first file.
    playFile(activePlaylist().entries[0])
    return
  }
  audio.play().catch((e) => {
    // AbortError: replaced by another file before it started. NotAllowedError:
    // the browser wants a click first (the play button then works).
    if (e.name !== 'AbortError' && e.name !== 'NotAllowedError') player.error = "This file can't be played"
  })
}

export function pause() {
  audio.pause()
}

export function toggle() {
  audio.paused ? play() : pause()
}

export function seek(seconds) {
  if (!player.node) return
  const max = player.duration || audio.duration || Infinity
  const t = Math.max(0, Math.min(seconds, max))
  audio.currentTime = t
  player.position = t
  player.resumedFrom = null
  savePosition()
}

export const skip = (seconds) => seek(audio.currentTime + seconds)
export const startOver = () => seek(0)

export function setSpeed(speed) {
  player.speed = speed
  audio.defaultPlaybackRate = speed
  audio.playbackRate = speed
  storage.set('myfiles-audio-speed', String(speed))
}

export function next({ auto = false } = {}) {
  const entry = nextInPlaylist()
  if (entry) playFile(entry, { auto })
}

// Back to the start of this file or, if it's only just started, the previous one.
export function previous() {
  const entry = previousInPlaylist()
  if (entry && audio.currentTime < 5) playFile(entry)
  else seek(0)
}

// Close the player (the position is kept).
export function stop() {
  savePosition()
  audio.pause()
  audio.removeAttribute('src')
  audio.load()
  Object.assign(player, {
    node: null, playing: false, loading: false, position: 0, duration: 0, error: '', resumedFrom: null, missing: false,
  })
  if ('mediaSession' in navigator) navigator.mediaSession.metadata = null
}

audio.addEventListener('play', () => (player.playing = true))
audio.addEventListener('pause', () => {
  player.playing = false
  savePosition()
})
audio.addEventListener('waiting', () => (player.loading = true))
audio.addEventListener('playing', () => (player.loading = false))
audio.addEventListener('canplay', () => (player.loading = false))
audio.addEventListener('durationchange', () => (player.duration = Number.isFinite(audio.duration) ? audio.duration : 0))
audio.addEventListener('timeupdate', () => {
  player.position = audio.currentTime
  if (Date.now() - lastSave >= SAVE_EVERY_MS) savePosition()
  updatePositionState()
})
audio.addEventListener('ended', () => {
  // Finished: next time it starts from the beginning. In the playlist: the
  // same file again (repeat one) or on to the next.
  if (player.node) storage.set(posKey(player.node.id), null)
  player.playing = false
  player.resumedFrom = null
  if (!player.node || !inPlaylist(player.node.id)) return
  if (activePlaylist().repeat === 'one') {
    audio.currentTime = 0
    play()
  } else if (nextInPlaylist()) next({ auto: true })
})
audio.addEventListener('error', () => {
  // (Replacing the file mid-load aborts it; that's not an error.)
  if (!player.node || !audio.error || audio.error.code === MediaError.MEDIA_ERR_ABORTED) return
  player.loading = false
  player.error = "This file can't be played"
  removeIfMissing(player.node, automatic)
})

// A playlist file failed to load. If it no longer exists on the server, take
// it out of every playlist and, if the playlist moved on by itself, carry on.
async function removeIfMissing(node, auto) {
  if (!player.playlists.some((p) => p.entries.some((e) => e.id === node.id))) return
  let status = 0
  try {
    status = (await fetch(contentUrl(node.id), { headers: { Range: 'bytes=0-0' } })).status
  } catch {
    return // can't reach the server: it may well still be there
  }
  if (status !== 404 || player.node?.id !== node.id) return
  const upNext = neighbour(1, node.id)
  for (const list of player.playlists) removeEntry(list, node.id)
  savePlaylists()
  if (auto && upNext && upNext.id !== node.id) playFile(upNext, { auto: true })
  else {
    player.missing = true
    player.error = 'This file no longer exists, so it was removed from the playlist'
  }
}
window.addEventListener('pagehide', savePosition)

// ------------------------------------------------------------ media keys, lock screen

function updateMediaSession() {
  if (!('mediaSession' in navigator) || !player.node) return
  navigator.mediaSession.metadata = new MediaMetadata({
    title: player.node.name,
    album: document.title,
    // The file's cover art on the lock screen / in the browser's media controls (none if it has no cover).
    artwork: [{ src: new URL(coverUrl(player.node.id), location.href).href, type: 'image/jpeg' }],
  })
  const handlers = {
    play,
    pause,
    seekbackward: () => skip(-BACK_SECONDS),
    seekforward: () => skip(FORWARD_SECONDS),
    seekto: (e) => seek(e.seekTime),
    previoustrack: previousInPlaylist() ? previous : null,
    nexttrack: nextInPlaylist() ? next : null,
  }
  for (const [action, handler] of Object.entries(handlers)) {
    try {
      navigator.mediaSession.setActionHandler(action, handler)
    } catch {
      // not supported by this browser
    }
  }
}

let lastPositionState = 0
function updatePositionState() {
  if (!('mediaSession' in navigator) || !navigator.mediaSession.setPositionState || Date.now() - lastPositionState < 1000) return
  lastPositionState = Date.now()
  if (!Number.isFinite(audio.duration) || audio.duration <= 0) return
  try {
    navigator.mediaSession.setPositionState({
      duration: audio.duration,
      playbackRate: audio.playbackRate,
      position: Math.min(audio.currentTime, audio.duration),
    })
  } catch {
    // ignore
  }
}

// ------------------------------------------------------------ playlists

function newId() {
  return Date.now().toString(36) + Math.random().toString(36).slice(2, 8)
}

function savePlaylists() {
  if (!userId) return
  storage.set(
    playlistsKey(),
    player.playlists.length ? JSON.stringify({ active: player.activeId, lists: player.playlists }) : null,
  )
  updateMediaSession() // previous / next may have changed
}

function setCurrent(id) {
  const list = activePlaylist()
  if (!list || list.current === id) return
  list.current = id
  savePlaylists()
}

export const playlistById = (id) => player.playlists.find((p) => p.id === id) ?? null

// Whether another playlist (not `except`) is already called `name` (ignoring case).
export function nameTaken(name, except = null) {
  const wanted = name.trim().toLowerCase()
  return player.playlists.some((p) => p !== except && p.name.toLowerCase() === wanted)
}

// A name for a new playlist that isn't taken: "Playlist", "Playlist 2", ...
export function suggestName() {
  if (!nameTaken('Playlist')) return 'Playlist'
  let n = 2
  while (nameTaken(`Playlist ${n}`)) n++
  return `Playlist ${n}`
}

export function createPlaylist(name) {
  const list = { id: newId(), name: name.trim(), repeat: 'off', entries: [], current: null }
  player.playlists.push(list)
  savePlaylists()
  return player.playlists[player.playlists.length - 1]
}

export function renamePlaylist(list, name) {
  list.name = name.trim()
  savePlaylists()
}

// Delete a playlist (not the files in it). If it's playing, the file plays on, on its own.
export function deletePlaylist(list) {
  player.playlists = player.playlists.filter((p) => p !== list)
  if (player.activeId === list.id) player.activeId = null
  savePlaylists()
}

// Move the playlist at `from` to `to` in the list of playlists (the order is kept).
export function movePlaylist(from, to) {
  if (from === to) return
  const [list] = player.playlists.splice(from, 1)
  player.playlists.splice(to, 0, list)
  savePlaylists()
}

export function setRepeat(list, mode) {
  list.repeat = mode
  savePlaylists()
}

// The file "Play" continues from in `list`.
export function currentEntry(list) {
  return list.entries.find((e) => e.id === list.current) ?? list.entries[0] ?? null
}

const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' })

// The audio files among `nodes` (a folder: the audio files directly inside it, by name).
export async function audioFilesIn(nodes) {
  const files = []
  for (const node of nodes) {
    if (node.is_dir) {
      const { items } = await api.folder(node.id)
      files.push(...items.filter((i) => !i.is_dir && i.kind === 'audio').sort((a, b) => collator.compare(a.name, b.name)))
    } else if (node.kind === 'audio') files.push(node)
  }
  return files
}

// Add audio `files` to the end of `list`, skipping ones already in it. Returns { found, added }.
export function addToPlaylist(list, files) {
  let added = 0
  for (const f of files) {
    if (list.entries.some((e) => e.id === f.id)) continue
    list.entries.push({ id: f.id, name: f.name, size: f.size })
    added++
  }
  // The file playing (on its own) was added: the playlist follows on from it.
  if (player.node && !inPlaylist(player.node.id) && list.entries.some((e) => e.id === player.node.id)) {
    player.activeId = list.id
    list.current = player.node.id
  }
  if (added || player.activeId === list.id) savePlaylists()
  return { found: files.length, added }
}

function removeEntry(list, id) {
  list.entries = list.entries.filter((e) => e.id !== id)
  if (list.current === id) list.current = null
}

// Files that were deleted: take them out of every playlist.
export function removeFilesFromPlaylists(ids) {
  const gone = new Set(ids)
  let changed = false
  for (const list of player.playlists) {
    for (const e of list.entries.filter((e) => gone.has(e.id))) {
      removeEntry(list, e.id)
      changed = true
    }
  }
  if (changed) savePlaylists()
}

// Ask the server which of `list`'s files still exist and remove the others.
// Does nothing if the server can't be reached (or is too old to answer).
export async function removeMissingFrom(list) {
  if (!list.entries.length) return
  let found
  try {
    found = new Set((await api.existingFiles(list.entries.map((e) => e.id))).ids)
  } catch {
    return
  }
  removeFilesFromPlaylists(list.entries.filter((e) => !found.has(e.id)).map((e) => e.id))
}

export function removeFromPlaylist(list, id) {
  removeEntry(list, id)
  savePlaylists()
}

export function moveInPlaylist(list, from, to) {
  if (from === to) return
  const [entry] = list.entries.splice(from, 1)
  list.entries.splice(to, 0, entry)
  savePlaylists()
}

// Random order; the file you're on moves to the top, so playback carries on from there.
export function shufflePlaylist(list) {
  const entries = [...list.entries]
  for (let i = entries.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1))
    ;[entries[i], entries[j]] = [entries[j], entries[i]]
  }
  const keep = list.current != null ? currentEntry(list) : null
  list.entries = keep ? [keep, ...entries.filter((e) => e !== keep)] : entries
  savePlaylists()
}

export function clearPlaylist(list) {
  list.entries = []
  list.current = null
  savePlaylists()
}

// Play `list` from the file you were on (at its saved position), or from `entry`.
export function playPlaylist(list, entry) {
  // After the last file has finished, the playlist starts again from the first.
  const finished = player.activeId === list.id && playlistFinished()
  const start = entry ?? (finished ? list.entries[0] : currentEntry(list))
  if (!start) return
  if (player.activeId !== list.id) {
    player.activeId = list.id
    savePlaylists()
  }
  playFile(start)
}
