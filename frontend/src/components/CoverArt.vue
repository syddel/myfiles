<script setup>
// An audio file's embedded cover art; the music icon while it loads, or if the file has none.
// The whole picture is shown, as large as fits (a picture that isn't square isn't cropped).
import { ref, watch } from 'vue'
import FileIcon from './FileIcon.vue'

const props = defineProps({
  src: String,
  iconSize: { type: Number, default: 20 },
})

const state = ref('loading') // loading | shown | none
watch(
  () => props.src,
  () => (state.value = 'loading'),
)
</script>

<template>
  <span class="relative flex shrink-0 items-center justify-center overflow-hidden">
    <FileIcon v-if="state !== 'shown'" kind="audio" :size="iconSize" />
    <img
      v-if="src && state !== 'none'"
      :key="src"
      :src="src"
      alt=""
      class="h-full w-full object-contain"
      :class="state === 'shown' ? '' : 'absolute opacity-0'"
      @load="state = 'shown'"
      @error="state = 'none'"
    />
  </span>
</template>
