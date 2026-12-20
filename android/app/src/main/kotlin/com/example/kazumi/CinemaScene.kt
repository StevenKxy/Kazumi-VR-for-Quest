package com.example.kazumi

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.os.SystemClock
import android.util.Log
import com.meta.spatial.core.Entity
import com.meta.spatial.core.Pose
import com.meta.spatial.runtime.DepthWrite
import com.meta.spatial.runtime.MaterialSidedness
import com.meta.spatial.runtime.Scene
import com.meta.spatial.runtime.SceneMaterial
import com.meta.spatial.runtime.SceneMesh
import com.meta.spatial.runtime.SceneObject
import com.meta.spatial.runtime.SceneTexture
import com.meta.spatial.toolkit.SceneObjectSystem
import com.meta.spatial.toolkit.Transform
import com.meta.spatial.toolkit.Visible
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CompletableFuture

/** Repeated playback position updates must not undo a manual light change. */
internal class CinemaLighting {
    private var wasPlaying = false
    var dimmed = false
        private set

    fun update(cinema: Boolean, playing: Boolean, toggle: Boolean = false): Boolean {
        val previous = dimmed
        dimmed = when {
            !cinema -> false
            toggle -> !dimmed
            playing != wasPlaying -> playing
            else -> dimmed
        }
        wasPlaying = cinema && playing
        return previous != dimmed
    }
}

/** Sample only on rendered frames. A reversal starts at the last displayed level. */
internal class CinemaFade {
    var level = 1f
        private set
    private var start = 1f
    private var goal = 1f
    private var startedAt = 0L
    val running get() = level != goal

    fun target(dim: Boolean, now: Long) {
        start = level
        goal = if (dim) .32f else 1f
        startedAt = now
    }

    fun advance(now: Long): Float {
        val t = ((now - startedAt) / 900f).coerceIn(0f, 1f)
        level = if (t >= 1f) goal else start + (goal - start) * t * t * (3f - 2f * t)
        return level
    }
}

/** The atlas is monochrome. Preserve its detail at every light level and keep alpha opaque. */
internal object CinemaSpill {
    const val bands = 13
    const val reach = CinemaHall.roomDepth * .7f

    fun band(z: Float): Int =
        ((-z / reach).coerceIn(0f, 1f) * (bands - 1) + .5f).toInt()

    fun gain(index: Int): Float {
        val t = index.toFloat() / (bands - 1)
        return .8f * (1f - t * t * (3f - 2f * t))
    }
}

// Pack copies horizontally to preserve the mirrored vertical texture origin.
internal class CinemaAtlas(pixels: IntArray, private val bands: Int = 1) {
    private val luminance = ByteArray(pixels.size) { (pixels[it] and 255).toByte() }
    private val palette = IntArray(256)
    private val rgba = IntArray(pixels.size * bands)
    private val buffer = ByteBuffer.allocateDirect(rgba.size * 4).order(ByteOrder.nativeOrder())
    private val words = buffer.asIntBuffer()

    fun shade(level: Int, tint: Int = 0, strength: Int = 0): ByteBuffer {
        val side = kotlin.math.sqrt(luminance.size.toDouble()).toInt()
        for (band in 0 until bands) {
            val energy = strength * CinemaSpill.gain(band)
            for (i in palette.indices) {
                val value = (i * level + 127) / 255
                // Add reflected light independently of the house-light fade.
                fun channel(shift: Int) = minOf(255, value +
                    ((i + 48) * ((tint ushr shift) and 255) * energy / 14000f).toInt())
                palette[i] = 0xff000000.toInt() or channel(16) or (channel(8) shl 8) or (channel(0) shl 16)
            }
            var dest = band * side
            for (i in luminance.indices) {
                rgba[dest++] = palette[luminance[i].toInt() and 255]
                if (bands > 1 && (i + 1) % side == 0) dest += (bands - 1) * side
            }
        }
        words.rewind()
        words.put(rgba)
        buffer.rewind()
        return buffer
    }
}

/** Keep the material and sampler bound while dimming the room. The aisle lights have a separate texture. */
internal class CinemaScene(context: Context, scene: Scene, objects: SceneObjectSystem) {
    private val size = 256
    private val atlasWidth = size * CinemaSpill.bands
    private val atlas = BitmapFactory.decodeResource(context.resources, R.drawable.cinema_surfaces,
        BitmapFactory.Options().apply {
            inScaled = false
            inSampleSize = 4
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }).let { bitmap ->
        try {
            require(bitmap.width == size && bitmap.height == size)
            val pixels = IntArray(size * size)
            bitmap.getPixels(pixels, 0, size, 0, 0, size, size)
            CinemaAtlas(pixels, CinemaSpill.bands)
        } finally {
            bitmap.recycle()
        }
    }
    private val surfaces = SceneTexture(atlasWidth, size, 1)
    private val aisle = SceneTexture(Color.valueOf(Color.WHITE))
    private fun material(texture: SceneTexture) = SceneMaterial(texture).apply {
        setUnlit(true)
        // Closed solids have outward winding. The enclosing shell faces inward.
        setSidedness(MaterialSidedness.FRONT_SIDED)
        setDepthWrite(DepthWrite.ENABLE)
    }
    private val roomMaterial = material(surfaces)
    private val lightMaterial = material(aisle)
    private val meshes = mutableListOf<SceneMesh>()
    private val entities = mutableListOf<Entity>()
    private val backrests = mutableMapOf<Int, Entity>()
    private val fade = CinemaFade()
    private var lastShade = 255
    private var lastUpload = 0L
    private var uploads = 0

    init {
        try {
            surfaces.update(atlas.shade(255), atlasWidth, size, atlasWidth * 4)
            Log.i("KazumiVR", "Cinema atlas uploaded ${atlasWidth}x$size RGBA")
            build(scene, objects)
        } catch (error: Exception) {
            destroy()
            throw error
        }
    }

    private fun build(scene: Scene, objects: SceneObjectSystem) {
        val room = CinemaGeometry()
        val lights = CinemaGeometry()
        CinemaHall.build(room, lights)
        fun attach(data: CinemaGeometry.Buffers, material: SceneMaterial): Entity {
            val mesh = data.mesh(material)
            meshes.add(mesh)
            val entity = Entity.create(Transform(), Visible(false))
            entities.add(entity)
            val obj = SceneObject(scene, mesh, "Cinema", entity)
            objects.addSceneObject(entity, CompletableFuture.completedFuture(obj))
            return entity
        }
        attach(room.buffers(), roomMaterial)
        attach(lights.buffers(), lightMaterial)
        for (bank in CinemaLayout.banks) attach(CinemaHall.seating(bank).buffers(), roomMaterial)
        for (row in CinemaLayout.selectableRows) {
            backrests[row] = attach(CinemaHall.centreBackrest(row).buffers(), roomMaterial)
        }
    }

    fun place(pose: Pose) {
        entities.forEach { it.setComponent(Transform(pose)) }
    }

    fun show(visible: Boolean, row: Int) {
        val hiddenSeat = backrests[row]
        entities.forEach { it.setComponent(Visible(visible && it != hiddenSeat)) }
    }

    fun occupy(row: Int) {
        backrests.forEach { (number, entity) -> entity.setComponent(Visible(number != row)) }
    }

    fun lights(dim: Boolean) {
        uploads = 0
        fade.target(dim, SystemClock.uptimeMillis())
    }

    private var tint = 0
    private var uploadedTint = 0

    private var strength = 0
    private var uploadedStrength = 0

    fun reflect(colors: IntArray?, level: Int) {
        strength = if (colors == null) 0 else level
        tint = if (colors == null) 0 else Color.rgb(
            colors.sumOf { Color.red(it) } / colors.size,
            colors.sumOf { Color.green(it) } / colors.size,
            colors.sumOf { Color.blue(it) } / colors.size)
    }

    fun advanceLights() {
        if (!fade.running && uploadedTint == tint && strength == uploadedStrength) return
        val now = SystemClock.uptimeMillis()
        if (now - lastUpload < 20L) return
        val shade = (fade.advance(now) * 255f + .5f).toInt()
        val fading = fade.running || shade != lastShade
        if (shade != lastShade || uploadedTint != tint || strength != uploadedStrength) {
            uploadedStrength = strength
            uploadedTint = tint
            surfaces.update(atlas.shade(shade, tint, strength), atlasWidth, size, atlasWidth * 4)
            lastUpload = now
            lastShade = shade
            uploads++
        }
        if (fading && !fade.running) Log.i("KazumiVR", "Cinema fade shade=$shade uploads=$uploads")
    }

    fun destroy() {
        backrests.clear()
        entities.forEach { it.destroy() }
        meshes.forEach { it.destroy() }
        roomMaterial.destroy()
        lightMaterial.destroy()
        aisle.destroy()
        surfaces.destroy()
    }
}

/** Generate one packed vertex buffer per material, without boxing individual floats. */
internal class CinemaGeometry {
    private class Box(
        val x: Float, val y: Float, val z: Float,
        val w: Float, val h: Float, val d: Float, val color: Int, val surface: CinemaSurface,
        val inside: Boolean, val rounded: Boolean, val buriedBottom: Boolean,
    )
    private val boxes = ArrayList<Box>()

    fun box(x: Float, y: Float, z: Float, w: Float, h: Float, d: Float, color: Int,
            surface: CinemaSurface = CinemaSurface.PLAIN, inside: Boolean = false, rounded: Boolean = false, buriedBottom: Boolean = false) {
        boxes.add(Box(x, y, z, w, h, d, color, surface, inside, rounded, buriedBottom))
    }

    class Buffers(vertices: Int, triangles: Int) {
        val positions = FloatArray(vertices * 3)
        val normals = FloatArray(positions.size)
        val uv = FloatArray(vertices * 2)
        val colors = IntArray(vertices)
        val indices = IntArray(triangles * 3)

        fun mesh(material: SceneMaterial): SceneMesh {
            orientForSpatial()
            return SceneMesh.meshWithMaterials(
                positions, normals, uv, colors, indices, intArrayOf(0, indices.size), arrayOf(material), false,
            )
        }

        // Construction uses (b-a) x (c-a) along the visible normal. The
        // front face seen on Quest for these SceneMesh vertices is reversed.
        // Convert once at upload, including the inward-facing enclosure.
        fun orientForSpatial() {
            for (i in indices.indices step 3) {
                val b = indices[i + 1]
                indices[i + 1] = indices[i + 2]
                indices[i + 2] = b
            }
        }
    }

    // Test the entire face against a single convex solid. A partially
    // covered face must remain, even if most of it lies inside a neighbour.
    private fun hiddenFaces(b: Box): Int {
        if (b.inside) return 0
        var mask = if (b.buriedBottom) 1 shl 5 else 0
        for (o in boxes) {
            if (o === b || o.inside) continue
            val x = kotlin.math.abs(b.x - o.x) * 2f
            if (x > b.w + o.w) continue
            val y = kotlin.math.abs(b.y - o.y) * 2f
            if (y > b.h + o.h) continue
            val z = kotlin.math.abs(b.z - o.z) * 2f
            if (z > b.d + o.d) continue
            val fitsX = x + b.w <= o.w
            val fitsY = y + b.h <= o.h
            val fitsZ = z + b.d <= o.d
            // The octagonal prism excludes four diagonal corners.
            val diagonal = o.w + o.h - 2 * minOf(.067f, o.h * .29f)
            if (fitsX && fitsY && (!o.rounded || x + b.w + y + b.h <= diagonal)) {
                if (covered(b.z - b.d/2, o.z, o.d, -1)) mask = mask or 1
                if (covered(b.z + b.d/2, o.z, o.d, 1)) mask = mask or 2
            }
            // Rounded end caps are contained by the tested rectangle. Keep
            // their side strips intact to preserve the bevel and UV seam.
            if (b.rounded) continue
            if (fitsY && fitsZ) {
                val lo = b.x - b.w/2
                val hi = b.x + b.w/2
                if (covered(lo, o.x, o.w, -1) && (!o.rounded || 2*kotlin.math.abs(lo-o.x)+y+b.h < diagonal)) mask = mask or 4
                if (covered(hi, o.x, o.w, 1) && (!o.rounded || 2*kotlin.math.abs(hi-o.x)+y+b.h < diagonal)) mask = mask or 8
            }
            if (fitsX && fitsZ) {
                val hi = b.y + b.h/2
                val lo = b.y - b.h/2
                if (covered(hi, o.y, o.h, 1) && (!o.rounded || 2*kotlin.math.abs(hi-o.y)+x+b.w < diagonal)) mask = mask or 16
                if (covered(lo, o.y, o.h, -1) && (!o.rounded || 2*kotlin.math.abs(lo-o.y)+x+b.w < diagonal)) mask = mask or 32
            }
        }
        return mask
    }

    private fun covered(point: Float, centre: Float, extent: Float, sign: Int): Boolean {
        val distance = (point - centre) * sign
        return distance >= -extent/2 && distance < extent/2 - .00001f
    }

    fun buffers(): Buffers {
        val hidden = IntArray(boxes.size) { hiddenFaces(boxes[it]) }
        val cushions = boxes.count { it.rounded }
        var quads = (boxes.size - cushions) * 6
        var caps = cushions * 2
        for (i in boxes.indices) {
            val count = Integer.bitCount(hidden[i])
            if (boxes[i].rounded) caps -= count else quads -= count
        }
        val result = Buffers(quads * 4 + cushions * 16 + caps * 8, quads * 2 + cushions * 16 + caps * 6)
        // Each corner index encodes the positive X, Y and Z sides in bits 0, 1 and 2.
        val faces = arrayOf(
            intArrayOf(2, 3, 1, 0), intArrayOf(4, 5, 7, 6),
            intArrayOf(0, 4, 6, 2), intArrayOf(5, 1, 3, 7),
            intArrayOf(6, 7, 3, 2), intArrayOf(0, 1, 5, 4),
        )
        val normals = arrayOf(
            floatArrayOf(0f, 0f, -1f), floatArrayOf(0f, 0f, 1f),
            floatArrayOf(-1f, 0f, 0f), floatArrayOf(1f, 0f, 0f),
            floatArrayOf(0f, 1f, 0f), floatArrayOf(0f, -1f, 0f),
        )
        val shades = floatArrayOf(.86f, .72f, .8f, .92f, 1f, .6f)
        val triangles = intArrayOf(0, 1, 2, 0, 2, 3)
        var vertex = 0
        var index = 0
        for ((boxIndex, box) in boxes.withIndex()) {
            val band = CinemaSpill.band(box.z)
            val tile = box.surface.ordinal
            val u = (tile % 4) * .25f + 9f / 1024f
            val v = (tile / 4) * .25f + 9f / 1024f
            val span = 238f / 1024f
            if (box.rounded) {
                // Two octagons joined by a strip. Smooth corner normals and a
                // dark lower edge keep the seat profile readable at distance.
                val radius = minOf(.067f, box.h * .29f)
                val x = box.w / 2
                val y = box.h / 2
                val xs = floatArrayOf(-x + radius, x - radius, x, x, x - radius, -x + radius, -x, -x)
                val ys = floatArrayOf(-y, -y, -y + radius, y - radius, y, y, y - radius, -y + radius)
                val rings = IntArray(4)
                for (ring in 0..3) {
                    if (hidden[boxIndex] and (1 shl ring) != 0) continue
                    rings[ring] = vertex
                    val side = if (ring % 2 == 0) -1f else 1f
                    for (i in 0..7) {
                        val base = vertex * 3
                        result.positions[base] = box.x + xs[i]
                        result.positions[base + 1] = box.y + ys[i]
                        result.positions[base + 2] = box.z + side * box.d / 2
                        val a = xs[i] / box.w + .5f
                        val b = ys[i] / box.h + .5f
                        if (ring < 2) {
                            result.normals[base + 2] = side
                        } else {
                            val angle = (i - 2.5f) * .78539816f
                            result.normals[base] = kotlin.math.cos(angle)
                            result.normals[base + 1] = kotlin.math.sin(angle)
                        }
                        result.uv[vertex * 2] = (band + u + span * (if (ring < 2) a else i / 8f)) / CinemaSpill.bands
                        result.uv[vertex * 2 + 1] = v + span * (if (ring < 2) b else (side + 1) / 2)
                        val brightness = if (ring < 2) .35f + .55f * b else .22f + .78f * b
                        result.colors[vertex++] = shadeColor(box.color, brightness)
                    }
                }
                for (ring in 0..1) {
                    if (hidden[boxIndex] and (1 shl ring) != 0) continue
                    val start = rings[ring]
                    for (i in 1..6) {
                        result.indices[index++] = start
                        result.indices[index++] = start + i + 1 - ring
                        result.indices[index++] = start + i + ring
                    }
                }
                for (i in 0..7) {
                    val a = rings[2] + i
                    val b = rings[2] + (i + 1) % 8
                    result.indices[index++] = a
                    result.indices[index++] = b
                    result.indices[index++] = b + 8
                    result.indices[index++] = a
                    result.indices[index++] = b + 8
                    result.indices[index++] = a + 8
                }
                continue
            }
            val direction = if (box.inside) -1f else 1f
            for ((face, corners) in faces.withIndex()) {
                if (hidden[boxIndex] and (1 shl face) != 0) continue
                val first = vertex
                val normal = normals[face]
                val shade = shades[if (box.inside) face xor 1 else face]
                val shaded = shadeColor(box.color, shade)
                // Bake a soft contact shadow into each upholstered panel.
                val lower = if (box.surface == CinemaSurface.FABRIC)
                    shadeColor(box.color, shade * .42f) else shaded
                for (i in corners.indices) {
                    val corner = corners[if (box.inside) 3 - i else i]
                    val base = vertex * 3
                    result.positions[base] = box.x + (if (corner and 1 == 0) -.5f else .5f) * box.w
                    result.positions[base + 1] = box.y + (if (corner and 2 == 0) -.5f else .5f) * box.h
                    result.positions[base + 2] = box.z + (if (corner and 4 == 0) -.5f else .5f) * box.d
                    for (axis in 0..2) result.normals[base + axis] = normal[axis] * direction
                    // Keep timber vertical on both the end walls and side walls.
                    val horizontal = if (face == 2 || face == 3) 4 else 1
                    val vertical = if (face >= 4) 4 else 2
                    result.uv[vertex * 2] = (band + (if (corner and horizontal == 0) u else u + span)) / CinemaSpill.bands
                    result.uv[vertex * 2 + 1] = if (corner and vertical == 0) v else v + span
                    result.colors[vertex++] = if (corner and 2 == 0) lower else shaded
                }
                for (offset in triangles) result.indices[index++] = first + offset
            }
        }
        check(vertex == result.colors.size && index == result.indices.size)
        return result
    }

    private fun shadeColor(color: Int, shade: Float): Int {
        fun channel(shift: Int) = (((color ushr shift) and 255) * shade).toInt() shl shift
        return 0xff000000.toInt() or channel(16) or channel(8) or channel(0)
    }

}
