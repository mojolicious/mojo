import {defineConfig} from 'vite';

// Stable names for committed assets (no node required at install time)
export default defineConfig({
  base: './',
  build: {
    cssCodeSplit: false,
    emptyOutDir: false,
    outDir: 'lib/Mojolicious/resources/public/mojo',
    rollupOptions: {
      input: 'assets/main.js',
      output: {assetFileNames: 'mojo[extname]', entryFileNames: 'mojo.js'}
    }
  }
});
