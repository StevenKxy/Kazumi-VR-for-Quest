package com.example.kazumi

/** Each slot occupies a 256 px square, with an 8 px gutter in cinema_surfaces.png.
 * The lower half mirrors the upper half for either texture origin. */
internal enum class CinemaSurface { PLAIN, OAK, FABRIC, FELT, TILE, CARPET, WALNUT, SCONCE }

/** Approved hall in screen space: +Z goes towards the screen, +Y upwards. */
internal object CinemaHall {
    private const val width = CinemaLayout.surroundWidth
    private const val halfWidth = width / 2
    private const val bayCount = 16
    const val roomDepth = bayCount * 2.87f
    private val black = 0xff020305.toInt()
    private val graphite = 0xff090a10.toInt()
    private val brass = 0xff694026.toInt()
    private val oak = 0xff995231.toInt()
    private val walnut = 0xff4a291a.toInt()
    private val seat = 0xff101b30.toInt()
    private val sides = listOf(-1f, 1f)

    fun build(room: CinemaGeometry, lights: CinemaGeometry) {
        room.box(0f, 0f, (1f - roomDepth) / 2, width + 7f, 32f, roomDepth + 1f, black, inside = true)
        // The playback layer is at z=0. Recess its dark surround away from both
        // the layer and the wall trims, including the corners at oblique angles.
        room.box(0f, 0f, .65f, width, width * 9f / 16f, .1f, 0xff010101.toInt())
        // Deck undersides face the sealed subfloor, never the auditorium.
        val apronDepth = -CinemaLayout.rowZ(0) - CinemaLayout.rowSpacing / 2
        room.box(0f, CinemaLayout.stageFloor - .3f, -apronDepth / 2, width + 6f,
            .6f, apronDepth, graphite, CinemaSurface.CARPET, buriedBottom = true)
        room.box(0f, -13.35f, -.64f, width + .6f, .9f, 1.22f, graphite)
        room.box(0f, -13.21f, -1.27f, width - 1, .026f, .02f, brass)
        for (side in sides) {
            val door = side * CinemaLayout.signX
            room.box(door, -.4f, .24f, 2.5f, 28f, .2f, graphite, CinemaSurface.FELT)
            room.box(side * (halfWidth + .18f), .1f, -.06f, .028f, 25.4f, .03f, brass)
            for (leaf in sides) {
                room.box(door + leaf * .4f, -12.68f, -.16f, .78f, 2.2f, .16f,
                    walnut, CinemaSurface.WALNUT)
            }
            room.box(door, CinemaLayout.signY, -.3f, CinemaLayout.signWidth + .12f,
                CinemaLayout.signHeight + .12f, .19f, black)
            room.box(side * 3.34f, 6.96f, .65f - roomDepth, 4.98f, 1.05f, .46f, graphite)
            room.box(side * 3.34f, 6.96f, .92f - roomDepth, 4.7f, .89f, .18f, black)
        }
        for (bay in 0 until bayCount) {
            val z = -1.5f - bay * 2.87f
            room.box(0f, 13.94f, z, width + 5.6f, .34f, 2.81f, graphite, CinemaSurface.FELT)
            for (side in sides) {
                val x = side * (halfWidth + 2.48f)
                room.box(x, -7.1f, z, .55f, 14.6f, 2.84f, walnut, CinemaSurface.WALNUT)
                room.box(x, 6.9f, z, .54f, 13.26f, 2.84f, oak, CinemaSurface.OAK)
                room.box(x - side * .35f, .2f, z, .24f, .3f, 2.86f, black)
                room.box(x - side * .49f, .24f, z, .07f, .037f, 2.77f, brass)
                room.box(x - side * .63f, 13.52f, z, 1.07f, .51f, 2.87f, black)
                room.box(x - side * 1.22f, 13.46f, z, .072f, .068f, 2.85f, 0xffd18b46.toInt())
                if (bay % 2 == 0) {
                    room.box(x - side * .47f, 6.79f, z, .45f, 13.65f, .115f, black)
                    room.box(x - side * .73f, 9.23f, z, .08f, 7.78f, .075f, brass)
                    room.box(x - side * .57f, 4.8f, z, .47f, 1.32f, .65f, black)
                    room.box(x - side * .83f, 4.8f, z, .07f, 1.24f, .57f, graphite, CinemaSurface.FELT)
                    room.box(x - side * .88f, 4.44f, z, .06f, .036f, .24f, brass)
                }
                for (strip in 0..3) {
                    val lampX = side * (6f + strip * 5f)
                    room.box(lampX, 13.64f, z, .51f, .17f, .51f, black)
                    if (bay % 2 == 1) room.box(lampX, 13.54f, z, .24f, .04f, .24f, 0xff5584bf.toInt())
                }
            }
        }
        val spacing = CinemaLayout.rowSpacing
        for (row in 0 until CinemaLayout.rowCount) {
            val z = CinemaLayout.rowZ(row)
            val floor = CinemaLayout.floorAt(z)
            room.box(0f, floor - .53f, z, width + 4.55f, 1.06f, spacing, graphite, CinemaSurface.CARPET, buriedBottom = true)
            val rise = CinemaLayout.floorAt(z - spacing) - floor
            val steps = if (row < CinemaLayout.viewerRow) 4 else 3
            val tread = spacing / steps
            for (side in sides) {
                for (aisle in listOf(CinemaLayout.aisleX, 23.68f)) {
                    for (step in 0 until steps) {
                        val edge = z + spacing / 2 - step * tread
                        val top = floor + step * rise / steps
                        if (step > 0) room.box(side * aisle, top - .51f, edge - tread / 2,
                            1.46f, 1.02f, tread, graphite, CinemaSurface.CARPET, buriedBottom = true)
                        lights.box(side * aisle, top + .006f, edge - .046f, 1.12f, .012f, .028f, brass, buriedBottom = true)
                    }
                }
            }
        }
        val rearEdge = CinemaLayout.rowZ(CinemaLayout.rowCount - 1) - spacing / 2
        val depth = roomDepth + rearEdge
        val rearFloor = CinemaLayout.floorAt(CinemaLayout.rowZ(CinemaLayout.rowCount - 1))
        room.box(0f, rearFloor - .5f, rearEdge - depth / 2,
            width + 4.55f, 1f, depth, graphite, CinemaSurface.CARPET, buriedBottom = true)
    }

    // Reuse an upholstered chair profile across each bank. Near seats get separate
    // cushions and armrests. Distant rows use continuous seat bases.
    fun seating(bank: IntRange): CinemaGeometry {
        val geometry = CinemaGeometry()
        for (row in 0 until CinemaLayout.rowCount) {
            val z = CinemaLayout.rowZ(row)
            val y = CinemaLayout.floorAt(z)
            val pitch = CinemaLayout.seatSpacing
            val near = row >= CinemaLayout.viewerRow - 2
            val center = (bank.first + bank.last) * pitch / 2
            geometry.box(center, y + .19f, z, bank.count() * pitch - .1f, .38f, .35f, black, buriedBottom = true)
            if (!near) geometry.box(center, y + .43f, z, bank.count() * pitch - .05f,
                .13f, .48f, seat, CinemaSurface.FABRIC)
            for (column in bank) {
                val x = column * pitch
                // Each selectable centre backrest can be hidden independently when occupied.
                if (column != 0 || row + 1 !in CinemaLayout.selectableRows) {
                    backrest(geometry, x, y, z)
                }
                if (near) {
                    geometry.box(x, y + .438f, z + .036f, pitch - .105f, .115f, .457f,
                        seat, CinemaSurface.FABRIC)
                    geometry.box(x + pitch / 2, y + .48f, z, .073f, .38f, .53f, graphite)
                }
            }
        }
        return geometry
    }

    fun centreBackrest(row: Int): CinemaGeometry {
        val z = CinemaLayout.rowZ(row - 1)
        return CinemaGeometry().also { backrest(it, 0f, CinemaLayout.floorAt(z), z) }
    }

    private fun backrest(geometry: CinemaGeometry, x: Float, y: Float, z: Float) {
        val pitch = CinemaLayout.seatSpacing
        geometry.box(x, y + .716f, z - .259f, pitch - .085f, .78f, .145f,
            seat, CinemaSurface.FABRIC, rounded = true)
    }
}
