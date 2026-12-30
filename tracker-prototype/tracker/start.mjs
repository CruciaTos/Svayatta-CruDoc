// npm run tracker: opens the tracker, starting it first if it isn't already running.
import { spawn } from 'node:child_process'
import { createServer } from 'vite'

// The port stays the same because the browser keeps saved records per address.
const port = 5199, url = `http://localhost:${port}/tracker/`
const page = await fetch(url, { signal: AbortSignal.timeout(5000) }).then((r) => r.text()).catch(() => '')

if (page.includes('Physio tracker prototype')) {
  console.log(`The tracker is already running. Opening ${url}`)
  const [cmd, ...args] = process.platform === 'win32' ? ['cmd', '/c', 'start', '', url] : [process.platform === 'darwin' ? 'open' : 'xdg-open', url]
  spawn(cmd, args, { stdio: 'ignore', detached: true }).on('error', () => console.log('Open that address in your browser.')).unref()
} else {
  try {
    const server = await createServer({ server: { port, strictPort: true, open: '/tracker/' } })
    await server.listen()
    console.log(`The tracker is running at ${url}\nKeep this window open. Press Ctrl+C to stop.`)
  } catch (e) {
    console.error(/already in use/.test(e.message) ? `Another program is using port ${port}. Close it, then try again.` : e)
    process.exit(1)
  }
}
