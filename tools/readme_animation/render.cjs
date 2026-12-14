const fs = require('node:fs')
const http = require('node:http')
const path = require('node:path')

const { chromium } = require('playwright')
const sharp = require('sharp')
const { GIFEncoder, applyPalette, quantize } = require('gifenc')

const sourceDirectory = __dirname
const outputDirectory = path.resolve(__dirname, '../../assets/readme')
const files = new Map([
  ['/', 'motion.html'],
  ['/motion.html', 'motion.html'],
  ['/motion.js', 'motion.js'],
  ['/three.module.min.js', 'three.module.min.js'],
  ['/meta-quest-touch-plus-right.glb', 'meta-quest-touch-plus-right.glb'],
  ['/controller-texture.png', 'controller-texture.png'],
])
const animationNames = [
  '01_trigger_a',
  '02_thumbstick_double',
  '03_b_button',
  '04_window_rotation',
  '05_screen_distance',
  '06_uniform_scale',
  '07_free_resize',
  '08_yaw',
  '09_pitch',
]

async function renderAnimations() {
  const server = http.createServer((request, response) => {
    const file = files.get(new URL(request.url, 'http://localhost').pathname)
    if (!file) {
      response.writeHead(404).end()
      return
    }

    let contentType = 'text/html'
    if (file.endsWith('.js')) contentType = 'text/javascript'
    if (file.endsWith('.glb')) contentType = 'model/gltf-binary'
    if (file.endsWith('.png')) contentType = 'image/png'
    response.setHeader('Content-Type', contentType)
    fs.createReadStream(path.join(sourceDirectory, file)).pipe(response)
  })

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve))
  const port = server.address().port
  const browser = await chromium.launch({ channel: 'msedge', headless: true })

  try {
    const page = await browser.newPage()
    page.on('pageerror', (error) => console.error(error.message))
    await page.goto('http://127.0.0.1:' + port + '/motion.html?capture')
    await page.waitForFunction(() => typeof window.draw === 'function')
    const durations = await page.evaluate(() => window.lengths)

    for (const [index, name] of animationNames.entries()) {
      const frames = []
      for (let frame = 0; frame < 32; frame += 1) {
        const image = await page.evaluate(([scene, time]) => {
          window.draw(scene, time)
          return document.querySelector('canvas').toDataURL().split(',')[1]
        }, [index + 1, frame / 32])
        frames.push(await sharp(Buffer.from(image, 'base64'))
          .resize(640, 480).removeAlpha().ensureAlpha().raw().toBuffer())
      }

      const palette = quantize(frames[0], 256, { format: 'rgb565' })
      const encoder = GIFEncoder()
      const delay = Math.round(durations[index] * 50 / frames.length)
      for (const frame of frames) {
        encoder.writeFrame(applyPalette(frame, palette, 'rgb565'), 640, 480, {
          palette, repeat: 0, delay,
        })
      }

      encoder.finish()
      fs.writeFileSync(path.join(outputDirectory, name + '.gif'), encoder.bytes())
      console.log('Rendered ' + name + '.gif')
    }
  } finally {
    await browser.close()
    server.close()
  }
}

renderAnimations().catch((error) => {
  console.error(error)
  process.exitCode = 1
})
