<script setup>
// One playlist: play, reorder (drag), remove, shuffle, repeat, clear, rename,
// delete, and "start all from the beginning".
import { computed, ref, watch } from 'vue'
import {
  ArrowLeft, EllipsisVertical, GripVertical, ListMusic, Pause, Pencil, Play, Repeat, Repeat1, RotateCcw, Shuffle, Trash2,
  Volume2, X,
} from '@lucide/vue'
import {
  activePlaylist, clearPlaylist, currentEntry, deletePlaylist, forgetPositions, inPlaylist, moveInPlaylist, nameTaken,
  playPlaylist, player, playlistFinished, removeFromPlaylist, removeMissingFrom, renamePlaylist, savedPosition, setRepeat, shufflePlaylist, toggle,
} from '../player'
import { formatSize } from '../format'
import { NEXT_REPEAT, REPEAT_LABELS, REPEAT_MESSAGES, formatTime } from '../audioFormat'
import { toast } from '../toast'
import ConfirmDialog from './ConfirmDialog.vue'
import FileIcon from './FileIcon.vue'
import PromptDialog from './PromptDialog.vue'

const props = defineProps({ list: Object })

// Opening a playlist removes the files in it that no longer exist.
watch(() => props.list?.id, () => props.list && removeMissingFrom(props.list), { immediate: true })

const confirming = ref(null) // 'clear' | 'restart' | 'delete' | 'rename'
const moreMenu = ref(false)
// Bumped to re-read saved positions after they're forgotten.
const positionsVersion = ref(0)

const entries = computed(() => props.list.entries)
// "Start all from the beginning" leaves the file in the player alone.
const keepsPlaying = computed(() => !!player.node && entries.value.some((e) => e.id === player.node.id))
const count = computed(() => `${entries.value.length} file${entries.value.length === 1 ? '' : 's'}`)
// Playing from this playlist (the same file may be in others too).
const playingFromPlaylist = computed(() => activePlaylist() === props.list && player.node && inPlaylist(player.node.id))
const playLabel = computed(() => {
  if (playingFromPlaylist.value) return player.playing ? 'Pause' : 'Play'
  return currentEntry(props.list) === entries.value[0] ? 'Play' : 'Continue'
})
const isPlaying = (entry) => playingFromPlaylist.value && player.node.id === entry.id

function playButton() {
  if (playingFromPlaylist.value && !playlistFinished()) toggle()
  else playPlaylist(props.list)
}

function cycleRepeat() {
  const mode = NEXT_REPEAT[props.list.repeat]
  setRepeat(props.list, mode)
  toast(REPEAT_MESSAGES[mode])
}

function subtitle(entry) {
  if (isPlaying(entry)) return `${player.playing ? 'Playing' : 'Paused'} · ${formatTime(player.position)}`
  void positionsVersion.value
  const saved = savedPosition(entry.id)
  return saved ? `Continue from ${formatTime(saved)}` : formatSize(entry.size)
}

function remove(entry) {
  removeFromPlaylist(props.list, entry.id)
  toast(`Removed "${entry.name}" from the playlist`)
}

function confirmed() {
  if (confirming.value === 'clear') clearPlaylist(props.list)
  else if (confirming.value === 'delete') {
    deletePlaylist(props.list)
    toast(`Deleted “${props.list.name}”`)
    location.hash = '#/playlists'
  } else {
    forgetPositions(entries.value.map((e) => e.id))
    positionsVersion.value++
    toast(keepsPlaying.value ? 'All other files will start from the beginning' : 'All files will start from the beginning')
  }
  confirming.value = null
}

function rename(name) {
  renamePlaylist(props.list, name)
  confirming.value = null
}

function shuffle() {
  shufflePlaylist(props.list)
  toast('Shuffled')
}

// ------------------------------------------------------------ drag to reorder

const dragFrom = ref(null)
const dragOver = ref(null)

function onDragStart(e, i) {
  dragFrom.value = i
  e.dataTransfer.effectAllowed = 'move'
  e.dataTransfer.setData('text/plain', String(i))
}

function onDragOver(e, i) {
  if (dragFrom.value == null) return
  e.preventDefault()
  dragOver.value = i
}

function onDrop(e, i) {
  e.preventDefault()
  if (dragFrom.value != null) moveInPlaylist(props.list, dragFrom.value, i)
  dragFrom.value = dragOver.value = null
}
</script>

<template>
  <main class="min-h-0 flex-1 overflow-auto" @click="moreMenu = false">
    <div class="mx-auto max-w-3xl px-3 py-4 sm:px-5">
      <a href="#/playlists" class="mb-2 inline-flex items-center gap-1 text-sm text-slate-500 hover:text-slate-800">
        <ArrowLeft :size="14" /> Playlists
      </a>
      <div class="mb-4 flex flex-wrap items-center gap-2">
        <h1 class="mr-auto min-w-0 truncate text-lg font-semibold">
          {{ list.name }}<span v-if="entries.length" class="font-normal text-slate-500"> · {{ count }}</span>
        </h1>
        <button v-if="entries.length" class="btn btn-primary" @click="playButton">
          <Pause v-if="playingFromPlaylist && player.playing" :size="16" />
          <Play v-else :size="16" />
          {{ playLabel }}
        </button>
        <button v-if="entries.length" class="btn btn-ghost" title="Shuffle" :disabled="entries.length < 2" @click="shuffle">
          <Shuffle :size="16" /><span class="hidden sm:inline">Shuffle</span>
        </button>
        <button
          class="btn"
          :class="list.repeat === 'off' ? 'btn-ghost' : 'bg-blue-50 text-blue-700 dark:text-blue-200'"
          :title="REPEAT_LABELS[list.repeat]"
          :aria-pressed="list.repeat !== 'off'"
          @click="cycleRepeat"
        >
          <Repeat1 v-if="list.repeat === 'one'" :size="16" /><Repeat v-else :size="16" />
          <span class="hidden sm:inline">Repeat</span>
        </button>
        <div class="relative">
          <button class="btn btn-ghost" title="More" @click.stop="moreMenu = !moreMenu"><EllipsisVertical :size="16" /></button>
          <div v-if="moreMenu" class="absolute right-0 z-30 mt-1 w-60 rounded-lg border border-slate-200 bg-surface py-1 text-sm shadow-lg">
            <button class="flex w-full items-center gap-2 px-4 py-2 hover:bg-slate-100" @click="confirming = 'rename'">
              <Pencil :size="16" /> Rename
            </button>
            <button
              class="flex w-full items-center gap-2 px-4 py-2 hover:bg-slate-100 disabled:opacity-40"
              :disabled="!entries.length"
              @click="confirming = 'restart'"
            >
              <RotateCcw :size="16" /> Start all from the beginning
            </button>
            <button
              class="flex w-full items-center gap-2 px-4 py-2 hover:bg-slate-100 disabled:opacity-40"
              :disabled="!entries.length"
              @click="confirming = 'clear'"
            >
              <X :size="16" /> Clear playlist
            </button>
            <button class="flex w-full items-center gap-2 px-4 py-2 text-red-600 hover:bg-slate-100" @click="confirming = 'delete'">
              <Trash2 :size="16" /> Delete playlist
            </button>
          </div>
        </div>
      </div>

      <div v-if="!entries.length" class="flex flex-col items-center px-4 py-20 text-center text-slate-500">
        <ListMusic :size="48" class="mb-3 text-slate-300" />
        <p class="font-medium text-slate-700">This playlist is empty</p>
        <p class="text-sm">Add audio files with “Add to playlist” in a file’s or folder’s menu (⋮ or right-click).</p>
      </div>

      <ol v-else class="divide-y divide-slate-100 rounded-lg border border-slate-200">
        <li
          v-for="(entry, i) in entries"
          :key="entry.id"
          draggable="true"
          class="group flex items-center gap-2 px-2 py-2"
          :class="[
            list.current === entry.id || isPlaying(entry) ? 'bg-blue-50' : 'hover:bg-slate-50',
            dragOver === i && dragFrom !== i ? 'outline-2 -outline-offset-2 outline-blue-400' : '',
          ]"
          @dragstart="onDragStart($event, i)"
          @dragover="onDragOver($event, i)"
          @dragleave="dragOver === i && (dragOver = null)"
          @drop="onDrop($event, i)"
          @dragend="dragFrom = dragOver = null"
        >
          <span class="cursor-grab text-slate-400" title="Drag to reorder"><GripVertical :size="16" /></span>
          <span class="w-6 text-center text-xs text-slate-500 tabular-nums">
            <template v-if="isPlaying(entry)">
              <Volume2 v-if="player.playing" :size="16" class="mx-auto text-blue-600" />
              <Pause v-else :size="16" class="mx-auto text-blue-600" />
            </template>
            <template v-else>{{ i + 1 }}</template>
          </span>
          <button class="flex min-w-0 flex-1 items-center gap-3 text-left" :title="`Play ${entry.name}`" @click="playPlaylist(list, entry)">
            <FileIcon kind="audio" class="shrink-0" />
            <span class="min-w-0">
              <span class="block truncate text-sm hover:underline">{{ entry.name }}</span>
              <span class="block text-xs text-slate-500 tabular-nums">{{ subtitle(entry) }}</span>
            </span>
          </button>
          <button
            class="rounded p-1 text-slate-400 hover:bg-slate-200 hover:text-slate-700 sm:opacity-0 sm:group-hover:opacity-100"
            title="Remove from the playlist"
            @click="remove(entry)"
          >
            <X :size="16" />
          </button>
        </li>
      </ol>
    </div>

    <ConfirmDialog
      v-if="confirming === 'clear'"
      title="Clear the playlist?"
      :message="`This removes all ${count} from “${list.name}”. The files themselves aren’t deleted.`"
      confirm-text="Clear"
      @close="confirming = null"
      @confirm="confirmed"
    />
    <ConfirmDialog
      v-if="confirming === 'restart'"
      title="Start all from the beginning?"
      :message="`This forgets where you stopped in each of the ${count} in the playlist, so they all play from the start.${keepsPlaying ? ' The file that’s playing isn’t changed.' : ''}`"
      confirm-text="Start from the beginning"
      :danger="false"
      @close="confirming = null"
      @confirm="confirmed"
    />
    <ConfirmDialog
      v-if="confirming === 'delete'"
      :title="`Delete “${list.name}”?`"
      message="The playlist is deleted. The files in it aren’t."
      confirm-text="Delete"
      @close="confirming = null"
      @confirm="confirmed"
    />
    <PromptDialog
      v-if="confirming === 'rename'"
      title="Rename playlist"
      label="Name"
      :initial="list.name"
      confirm-text="Rename"
      :validate="(name) => (nameTaken(name, list) ? `There’s already a playlist called “${name}”` : '')"
      @close="confirming = null"
      @submit="rename"
    />
  </main>
</template>
