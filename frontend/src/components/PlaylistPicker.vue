<script setup>
// "Add to playlist": pick one of the playlists, or make a new one. With no
// playlists yet, it goes straight to naming a new one.
import { ref } from 'vue'
import { ListMusic, Plus } from 'lucide-vue-next'
import { createPlaylist, nameTaken, player, suggestName } from '../player'
import Modal from './Modal.vue'
import PromptDialog from './PromptDialog.vue'

const emit = defineEmits(['close', 'pick'])
const naming = ref(player.playlists.length === 0)

const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`
const validate = (name) => (nameTaken(name) ? `There’s already a playlist called “${name}”` : '')

function create(name) {
  emit('pick', createPlaylist(name))
}
</script>

<template>
  <PromptDialog
    v-if="naming"
    title="New playlist"
    label="Name"
    :initial="suggestName()"
    confirm-text="Create"
    :validate="validate"
    @close="emit('close')"
    @submit="create"
  />
  <Modal v-else title="Add to playlist" @close="emit('close')">
    <ul class="-mx-2">
      <li v-for="list in player.playlists" :key="list.id">
        <button class="flex w-full items-center gap-3 rounded-md px-2 py-2 text-left hover:bg-slate-100" @click="emit('pick', list)">
          <ListMusic :size="18" class="shrink-0 text-purple-500" />
          <span class="min-w-0 flex-1">
            <span class="block truncate text-sm font-medium">{{ list.name }}</span>
            <span class="block text-xs text-slate-500">{{ plural(list.entries.length, 'file') }}</span>
          </span>
        </button>
      </li>
      <li>
        <button class="flex w-full items-center gap-3 rounded-md px-2 py-2 text-left text-sm hover:bg-slate-100" @click="naming = true">
          <Plus :size="18" class="shrink-0 text-slate-500" /> New playlist…
        </button>
      </li>
    </ul>
  </Modal>
</template>
