import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

export default defineConfig({
  plugins: [react()],
  server: { port: 5173, open: true },
  /* Papka nomi ataylab oʻzgartirilgan: "assets" ostidagi baʼzi fayllar
     brauzerlarda notoʻgʻri (HTML) holda keshlanib qolgan boʻlishi mumkin. */
  build: { assetsDir: 'fayllar' }
})
