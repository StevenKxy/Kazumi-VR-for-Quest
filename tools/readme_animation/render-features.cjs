const fs = require('node:fs')
const http = require('node:http')
const path = require('node:path')

const { chromium } = require('playwright')
const sharp = require('sharp')
const { GIFEncoder, applyPalette, quantize } = require('gifenc')

const outputDirectory = path.resolve(__dirname, '../../assets/readme')
const server = http.createServer((request, response) => {
  response.setHeader('Content-Type', 'text/html')
  fs.createReadStream(path.join(__dirname, 'quest_features.html')).pipe(response)
})

async function render() {
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve))
  const browser = await chromium.launch({ channel: 'msedge', headless: true })
  try {
    const page = await browser.newPage()
    await page.goto('http://127.0.0.1:' + server.address().port)
    await page.waitForFunction(() => typeof window.draw === 'function')
    for (const [kind, name, duration] of [
      [0, '10_floating_windows', 6.4],
      [1, '11_floating_danmaku', 7.2],
    ]) {
      const frames = []
      if (process.argv.includes('--danmaku') && kind !== 1) continue
      const delay = kind === 1 ? 50 : 67
      const frameCount = Math.round(duration * 1000 / delay)
      for (let frame = 0; frame < frameCount; frame += 1) {
        const image = await page.evaluate(([scene, time]) => {
          window.draw(scene, time)
          return document.querySelector('canvas').toDataURL().split(',')[1]
        }, [kind, frame / frameCount])
        frames.push(await sharp(Buffer.from(image, 'base64'))
          .resize(640, 480).removeAlpha().ensureAlpha().raw().toBuffer())
      }
      const paletteSamples = Buffer.concat(frames.filter((_, index) => index % 3 === 0))
      const palette = quantize(paletteSamples, 256, { format: 'rgb565' })
      const encoder = GIFEncoder()
      for (const frame of frames) {
        encoder.writeFrame(applyPalette(frame, palette, 'rgb565'), 640, 480, {
          palette, repeat: 0, delay,
        })
      }
      encoder.finish()
      fs.writeFileSync(path.join(outputDirectory, name + '.gif'), encoder.bytes())
    }
  } finally {
    await browser.close()
    server.close()
  }
}

render().catch((error) => {
  console.error(error)
  process.exitCode = 1
})
