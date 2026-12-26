<script setup>
// All the playlists: open one, make one, rename, delete or reorder (drag) them.
import { ref } from 'vue'
import { GripVertical, ListMusic, Pause, Pencil, Plus, Repeat, Repeat1, Trash2, Volume2 } from '@lucide/vue'
import {
  activePlaylist, createPlaylist, deletePlaylist, inPlaylist, movePlaylist, nameTaken, player, renamePlaylist, suggestName,
} from '../player'
import { toast } from '../toast'
import ConfirmDialog from './ConfirmDialog.vue'
import PromptDialog from './PromptDialog.vue'

const dialog = ref(null) // { type: 'new' | 'rename' | 'delete', list }

const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`
const playing = (list) => activePlaylist() === list && player.node && inPlaylist(player.node.id)

function create(name) {
  const list = createPlaylist(name)
  dialog.value = null
  location.hash = `#/playlist/${list.id}`
}

function rename(name) {
  renamePlaylist(dialog.value.list, name)
  dialog.value = null
}

function remove() {
  const { list } = dialog.value
  deletePlaylist(list)
  dialog.value = null
  toast(`Deleted “${list.name}”`)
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
  if (dragFrom.value != null) movePlaylist(dragFrom.value, i)
  dragFrom.value = dragOver.value = null
}
</script>

<template>
  <main class="min-h-0 flex-1 overflow-auto">
    <div class="mx-auto max-w-3xl px-3 py-4 sm:px-5">
      <div class="mb-4 flex items-center gap-2">
        <h1 class="mr-auto text-lg font-semibold">Playlists</h1>
        <button class="btn btn-primary" @click="dialog = { type: 'new' }"><Plus :size="16" /> New playlist</button>
      </div>

      <div v-if="!player.playlists.length" class="flex flex-col items-center px-4 py-20 text-center text-slate-500">
        <ListMusic :size="48" class="mb-3 text-slate-300" />
        <p class="font-medium text-slate-700">No playlists yet</p>
        <p class="text-sm">Make one with “New playlist”, or use “Add to playlist” in an audio file’s or folder’s menu (⋮ or right-click).</p>
      </div>

      <ul v-else class="divide-y divide-slate-100 rounded-lg border border-slate-200">
        <li
          v-for="(list, i) in player.playlists"
          :key="list.id"
          draggable="true"
          class="group flex items-center gap-2 px-2 py-2 hover:bg-slate-50"
          :class="dragOver === i && dragFrom !== i ? 'outline-2 -outline-offset-2 outline-blue-400' : ''"
          @dragstart="onDragStart($event, i)"
          @dragover="onDragOver($event, i)"
          @dragleave="dragOver === i && (dragOver = null)"
          @drop="onDrop($event, i)"
          @dragend="dragFrom = dragOver = null"
        >
          <span class="cursor-grab text-slate-400" title="Drag to reorder"><GripVertical :size="16" /></span>
          <a draggable="false" :href="`#/playlist/${list.id}`" class="flex min-w-0 flex-1 items-center gap-3">
            <component
              :is="playing(list) ? (player.playing ? Volume2 : Pause) : ListMusic"
              :size="20"
              class="shrink-0"
              :class="playing(list) ? 'text-blue-600' : 'text-purple-500'"
            />
            <span class="min-w-0">
              <span class="block truncate text-sm font-medium hover:underline">{{ list.name }}</span>
              <span class="flex items-center gap-1 text-xs text-slate-500">
                {{ plural(list.entries.length, 'file') }}
                <template v-if="list.repeat !== 'off'">
                  · <Repeat1 v-if="list.repeat === 'one'" :size="12" /><Repeat v-else :size="12" />
                  {{ list.repeat === 'one' ? 'repeat one' : 'repeat' }}
                </template>
                <template v-if="playing(list)"> · {{ player.playing ? 'playing' : 'paused' }}</template>
              </span>
            </span>
          </a>
          <button
            class="rounded p-1.5 text-slate-400 hover:bg-slate-200 hover:text-slate-700 sm:opacity-0 sm:group-hover:opacity-100"
            title="Rename"
            @click="dialog = { type: 'rename', list }"
          >
            <Pencil :size="16" />
          </button>
          <button
            class="rounded p-1.5 text-slate-400 hover:bg-red-100 hover:text-red-700 sm:opacity-0 sm:group-hover:opacity-100"
            title="Delete playlist"
            @click="dialog = { type: 'delete', list }"
          >
            <Trash2 :size="16" />
          </button>
        </li>
      </ul>
    </div>

    <PromptDialog
      v-if="dialog?.type === 'new'"
      title="New playlist"
      label="Name"
      :initial="suggestName()"
      confirm-text="Create"
      :validate="(name) => (nameTaken(name) ? `There’s already a playlist called “${name}”` : '')"
      @close="dialog = null"
      @submit="create"
    />
    <PromptDialog
      v-if="dialog?.type === 'rename'"
      title="Rename playlist"
      label="Name"
      :initial="dialog.list.name"
      confirm-text="Rename"
      :validate="(name) => (nameTaken(name, dialog.list) ? `There’s already a playlist called “${name}”` : '')"
      @close="dialog = null"
      @submit="rename"
    />
    <ConfirmDialog
      v-if="dialog?.type === 'delete'"
      :title="`Delete “${dialog.list.name}”?`"
      message="The playlist is deleted. The files in it aren’t."
      confirm-text="Delete"
      @close="dialog = null"
      @confirm="remove"
    />
  </main>
</template>
