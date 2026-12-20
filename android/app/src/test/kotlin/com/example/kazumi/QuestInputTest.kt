package com.example.kazumi

import com.meta.spatial.core.Pose
import com.meta.spatial.core.Quaternion
import com.meta.spatial.core.Vector3
import com.meta.spatial.runtime.ButtonBits
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class QuestInputTest {
    @Test fun briefRayDriftDoesNotBecomeADragAndRealDragsStayFree() {
        val tap = MainTapAnchor()
        assertTrue(tap.hold(45f/1920, 12f/1080, 70))
        assertTrue(tap.hold(0f, 50f/1080, 140))
        assertFalse(tap.hold(40f/1920, 40f/1080, 145))
        assertFalse(tap.hold(0f, 0f, 150))
        assertFalse(MainTapAnchor().hold(0f, .001f, 170))
        assertFalse(MainTapAnchor().hold(.05f, 0f, 12))
    }

    @Test fun missingAxesDoNotSwallowClicksAfterWindowLaunch() {
        val trigger = TriggerInput()
        val tuning = ControllerTuning()
        trigger.sample(.8f, 100L, tuning)
        assertTrue(trigger.update(true, true, 105L))
        assertFalse(trigger.update(true, false, 500L))
        assertTrue(trigger.down)
        assertTrue(trigger.update(false, true, 501L))
        assertFalse(trigger.down)
        assertTrue(trigger.update(true, true, 650L))
        trigger.sample(.9f, 656L, tuning)
        assertFalse(trigger.update(true, false, 660L))
        trigger.sample(0f, 700L, tuning)
        assertTrue(trigger.update(false, true, 704L))
        assertFalse(trigger.down)
    }

    @Test fun changingDisplayDropsIdleSampleAndPreservesAnActiveDrag() {
        val trigger = TriggerInput()
        trigger.sample(.02f, 100L, ControllerTuning())
        trigger.displayChanged()
        assertTrue(trigger.update(true, true, 101L))
        trigger.displayChanged()
        assertFalse(trigger.update(true, false, 103L))
        assertTrue(trigger.update(false, true, 104L))
        assertFalse(trigger.down)
    }

    @Test fun freshPressureStillRespectsThresholdAndHysteresis() {
        val trigger = TriggerInput()
        val tuning = ControllerTuning(threshold = 80)
        trigger.sample(.6f, 100L, tuning)
        assertFalse(trigger.update(true, true, 104L))
        trigger.sample(.9f, 110L, tuning)
        assertTrue(trigger.update(true, false, 114L))
        trigger.sample(.6f, 120L, tuning)
        assertFalse(trigger.update(false, true, 124L))
        assertTrue(trigger.down)
        trigger.sample(.2f, 130L, tuning)
        assertTrue(trigger.update(false, false, 134L))
        assertFalse(trigger.down)
    }

    @Test fun lockedCornerKeepsOppositePointAndVideoShape() {
        val start = ScreenFrame(Pose(Vector3(0f, 0f, 2f)), 2f, 1f)
        for (ratio in listOf(4f / 3f, 9f / 16f, 2.35f)) {
            val frame = start.fitAspect(ratio)
            val fixed = frame.pose * Vector3(-frame.width / 2, -frame.height / 2, 0f)
            for (drag in listOf(-10f, .7f, 20f)) {
                val next = frame.resize(1 to 1, Vector3(drag, 0f, 0f), ratio)
                assertEquals(ratio, next.aspect, .0001f)
                val point = next.pose * Vector3(-next.width / 2, -next.height / 2, 0f)
                assertEquals(0f, (point - fixed).length(), .0001f)
            }
        }
    }

    @Test fun atlasRetainsContrastAndOpacityAcrossAFullLightCycle() {
        val atlas = CinemaAtlas(intArrayOf(0xff505050.toInt(), 0xffeeeeee.toInt(), -1))
        for (shade in (255 downTo 82) + (82..255)) {
            val buffer = atlas.shade(shade)
            assertTrue(buffer.isDirect)
            assertEquals(12, buffer.remaining())
            assertEquals(shade, buffer.get(8).toInt() and 255)
            assertTrue((buffer.get(0).toInt() and 255) < (buffer.get(4).toInt() and 255))
            for (offset in 0..8 step 4) assertEquals(255, buffer.get(offset + 3).toInt() and 255)
        }
    }

    @Test fun selectableSeatsKeepOnlyTheRoundedBackrest() {
        for (row in CinemaLayout.selectableRows) {
            val mesh = CinemaHall.centreBackrest(row).buffers()
            assertEquals(32, mesh.colors.size)
            assertEquals(28, mesh.indices.size / 3)
            assertEquals(8, mesh.colors.indices.count { mesh.normals[it*3+2] > .99f })
            assertEquals(8, mesh.colors.indices.count { mesh.normals[it*3+2] < -.99f })
        }
    }

    @Test fun banksRetainOneRoundedBackrestPerFixedSeat() {
        for (bank in CinemaLayout.banks) {
            val data = CinemaHall.seating(bank).buffers()
            val fixed = bank.count() * CinemaLayout.rowCount -
                (if (0 in bank) CinemaLayout.selectableRows.count() else 0)
            assertEquals(fixed * 16, data.colors.indices.count {
                val x = kotlin.math.abs(data.normals[3 * it])
                x > 0.01f && x < .99f
            })
            assertTrue(data.indices.all { it in data.colors.indices })
        }
    }

    @Test fun roundedCapsRequireFullCoverageAndKeepBothSideRings() {
        fun pair(offset: Float): CinemaGeometry.Buffers {
            val mesh = CinemaGeometry()
            mesh.box(0f, 0f, 0f, 2f, 2f, 1f, -1, rounded = true)
            mesh.box(offset, 0f, .6f, 1f, 1f, .4f, -1, rounded = true)
            return mesh.buffers()
        }
        assertEquals(56, pair(0f).colors.size)
        assertEquals(50, pair(0f).indices.size / 3)
        assertEquals(64, pair(.6f).colors.size)
        assertEquals(56, pair(.6f).indices.size / 3)
    }

    @Test fun hallUsesNonDegenerateTextureCoordinatesAndFitsTheMobileMeshBudget() {
        val room = CinemaGeometry()
        val lights = CinemaGeometry()
        CinemaHall.build(room, lights)
        val seats = CinemaLayout.banks.map(CinemaHall::seating)
        val backs = CinemaLayout.selectableRows.map(CinemaHall::centreBackrest)
        for (geometry in listOf(room, lights) + seats + backs) {
            val data = geometry.buffers()
            assertTrue(data.colors.size in 1..65535)
            assertTrue(data.uv.all { it in 0f..1f })
            data.orientForSpatial()
            fun vector(values: FloatArray, index: Int): Vector3 {
                val p = data.indices[index] * 3
                return Vector3(values[p], values[p + 1], values[p + 2])
            }
            for (i in data.indices.indices step 3) {
                val origin = vector(data.positions, i)
                val front = (vector(data.positions, i + 2) - origin)
                    .cross(vector(data.positions, i + 1) - origin)
                for (j in i..i+2) assertTrue(front.dot(vector(data.normals, j)) > 0f)
                val a = data.indices[i] * 2
                val b = data.indices[i + 1] * 2
                val c = data.indices[i + 2] * 2
                val uv = data.uv
                val area = (uv[b] - uv[a]) * (uv[c + 1] - uv[a + 1]) -
                    (uv[c] - uv[a]) * (uv[b + 1] - uv[a + 1])
                assertTrue(kotlin.math.abs(area) > .00001f)
            }
        }
    }

    @Test fun cinemaLocksDistanceAndSizeAndPlacesPanelsBelowAxis() {
        val viewer = Vector3(1f, 1.6f, -2f)
        val requested = ScreenFrame(Pose(Vector3(2f, 2f, 1f),
            Quaternion.fromEuler(12f, 15f, 24f)), 2f, 2f, true)
        val screen = CinemaLayout.screen(requested, viewer)
        assertEquals(CinemaLayout.distance, (screen.pose.t - viewer).length(), .0001f)
        assertEquals(16f/9f, screen.aspect, .0001f)
        assertFalse(screen.curved)
        assertEquals(requested.pose.q, screen.pose.q)
        val axis = Quaternion.lookRotation((screen.pose.t - viewer).normalize(), screen.pose.up())
        val local = Pose(viewer, axis).inverse()
        val windows = (0..2).map { CinemaLayout.popup(screen, viewer, it) }
        for ((slot, window) in windows.withIndex()) {
            val point = local * window.pose.t
            assertTrue(point.y < 0f)
            val yaw = listOf(0f,-24f,24f)[slot]
            val expected = axis * Quaternion.fromEuler(0f, yaw, 0f) * Quaternion.fromEuler(36f, 0f, 0f)
            assertEquals(expected, window.pose.q)
            val offset = Pose(viewer, expected).inverse() * window.pose.t
            assertEquals(listOf(0f,-.09f,.09f)[slot],offset.x,.0001f)
            assertEquals(0f,offset.y,.0001f)
            assertEquals(CinemaLayout.popupDistance,offset.z,.0001f)
            assertEquals(.28f, window.width, .0001f)
            assertEquals(.75f, window.aspect, .0001f)
            assertEquals(1f, window.gripScale(1f), .0001f)
            assertEquals(window.width, window.resize(1 to 1, Vector3(0f)).width, .0001f)
            assertEquals(1f, window.copy(width = .222f).gripScale(1f), .0001f)
        }
        val bounds = windows.map { window ->
            val slopes = listOf(-.5f, .5f).flatMap { x -> listOf(-.5f, .5f).map { y ->
                val corner = local * (window.pose * Vector3(window.width * x, window.height * y, 0f))
                corner.x / corner.z
            } }
            slopes.min() to slopes.max()
        }
        assertTrue(bounds[1].second < bounds[0].first && bounds[0].second < bounds[2].first)
        assertEquals(0f, (local * windows[0].pose.t).x, .0001f)
        assertTrue((local * windows[1].pose.t).x < 0f)
        assertTrue((local * windows[2].pose.t).x > 0f)
    }

    @Test fun cinemaPopupTopsStayBelowTheBigScreen() {
        val viewer = Vector3(0f, 0f, 0f)
        val screen = CinemaLayout.screen(ScreenFrame(Pose(Vector3(0f, 0f, 2f)), 2f, 1f), viewer)
        val bottomSlope = -screen.height / (2f * CinemaLayout.distance)
        for (slot in 0..2) {
            val window = CinemaLayout.popup(screen, viewer, slot)
            for (x in listOf(-.5f, .5f)) {
                val top = window.pose * Vector3(window.width * x, window.height / 2f, 0f)
                assertTrue(top.y / top.z < bottomSlope)
            }
        }
    }

    @Test fun threeSeatingBlocksPlaceViewerOnASeatAndKeepWindowsAboveTheFrontRow() {
        assertEquals(listOf(-24..-9, -6..6, 9..24), CinemaLayout.banks)
        assertEquals(.9f, CinemaLayout.seatSpacing, .0001f)
        assertEquals(CinemaLayout.stageFloor, CinemaLayout.floorAt(CinemaLayout.rowZ(0)), .0001f)
        val viewer = CinemaLayout.eye
        val seatZ = CinemaLayout.rowZ(CinemaLayout.viewerRow)
        assertEquals(.22f, viewer.z - seatZ, .0001f)
        assertEquals(1.38f, viewer.y - CinemaLayout.floorAt(seatZ), .0001f)
        val screen = CinemaLayout.atSeat(viewer, Pose().q)
        val frontZ = CinemaLayout.rowZ(CinemaLayout.viewerRow - 1)
        val frontBackZ = frontZ - .38f
        val frontBackTop = CinemaLayout.floorAt(frontZ) + 1.106f
        for (row in 0 until CinemaLayout.viewerRow) {
            val z = CinemaLayout.rowZ(row)
            val sightY = viewer.y + (-screen.height / 2 - viewer.y) * (z - .38f - viewer.z) / -viewer.z
            assertTrue(sightY > CinemaLayout.floorAt(z) + 1.106f)
        }
        for (slot in 0..2) {
            val window = CinemaLayout.popup(screen, viewer, slot)
            for (x in listOf(-.5f, .5f)) {
                for (y in listOf(-.5f, .5f)) {
                    val corner = window.pose * Vector3(window.width * x, window.height * y, 0f)
                    // In front of the row, the whole window clears the highest
                    // backrest. Any closer corner is already on the viewer side.
                    val fraction = (frontBackZ - viewer.z) / (corner.z - viewer.z)
                    val clearanceY = viewer.y + (corner.y - viewer.y) * fraction
                    assertTrue(corner.z < frontBackZ || clearanceY > frontBackTop + .1f)
                    assertTrue(corner.y > frontBackTop + .1f)
                }
            }
        }
    }

    @Test fun giantScreenAndBothSignsAreReachable() {
        val viewer = Vector3(0f, 0f, 0f)
        val screen = CinemaLayout.atSeat(viewer, Pose().q)
        assertEquals(30f, screen.pose.t.length(), .0001f)
        assertEquals(3f, Math.toDegrees(kotlin.math.atan2(screen.pose.t.y, screen.pose.t.z).toDouble()).toFloat(), .0001f)
        assertEquals(40.75524f, screen.width, .0001f)
        assertEquals(22.92483f, screen.height, .0001f)
        assertEquals(2f, (CinemaLayout.surroundWidth - screen.width) / 2, .0001f)
        val exit = CinemaLayout.exit(screen)
        val lights = CinemaLayout.lightSwitch(screen)
        assertTrue(exit.pose.t.x + exit.width / 2 < -screen.width / 2)
        assertTrue(lights.pose.t.x - lights.width / 2 > screen.width / 2)
        val rows = CinemaLayout.rowPanel(screen)
        assertTrue(rows.pose.t.x - rows.width / 2 > screen.width / 2)
        for (panel in listOf(screen, exit, lights, rows)) {
            for (x in listOf(-.5f, 0f, .5f)) {
                for (y in listOf(-.5f, 0f, .5f)) {
                    val target = panel.pose * panel.pointAt(x * panel.width, y * panel.height)
                    val ray = Pose(viewer, Quaternion.lookRotation(target.normalize(), screen.pose.up()))
                    val hit = requireNotNull(panel.intersect(ray))
                    assertEquals(x * panel.width, hit.x, .0002f)
                    assertEquals(y * panel.height, hit.y, .0001f)
                }
            }
        }
    }

    @Test fun rowSelectionStaysInBoundsAndSurvivesScreenRotation() {
        assertEquals(listOf(18, 21, 24), CinemaLayout.selectableRows.toList())
        assertEquals(18, CinemaLayout.validRow(19))
        assertEquals(18, CinemaLayout.changeRow(18, -1))
        assertEquals(24, CinemaLayout.changeRow(24, 1))
        assertEquals(21, CinemaLayout.changeRow(18, CinemaLayout.rowButton(.83f)))
        assertEquals(21, CinemaLayout.changeRow(24, CinemaLayout.rowButton(.1f)))
        assertEquals(21, CinemaLayout.changeRow(21, CinemaLayout.rowButton(.5f)))
        val viewer = Vector3(1f, 2f, -1f)
        val rotation = Quaternion.fromEuler(31f, 15f, 20f)
        for (row in CinemaLayout.selectableRows) {
            val eye = CinemaLayout.eyeAt(row)
            val frame = CinemaLayout.atSeat(viewer, rotation, row)
            val locked = CinemaLayout.screen(frame, viewer, row)
            assertEquals(0f, (locked.pose * eye - viewer).length(), .0001f)
            for (index in 0 until row - 1) {
                val z = CinemaLayout.rowZ(index)
                val bottom = eye.y + (-frame.height / 2 - eye.y) * (z - .38f - eye.z) / -eye.z
                assertTrue(bottom > CinemaLayout.floorAt(z) + 1.106f)
            }
            for (slot in 0..2) {
                val popup = CinemaLayout.popup(locked, viewer, slot)
                for (side in listOf(-.5f, .5f)) {
                    val point = popup.pose * Vector3(popup.width * side, popup.height / 2, 0f)
                    val ray = Pose(viewer, Quaternion.lookRotation((point - viewer).normalize(), locked.pose.up()))
                    assertTrue(requireNotNull(locked.intersect(ray)).y < -locked.height / 2)
                }
            }
        }
    }

    @Test fun fadeIsContinuousOnReversalAndStopsAtBothEndpoints() {
        val fade = CinemaFade()
        fade.target(true, 0L)
        assertEquals(1f, fade.advance(0L), .0001f)
        val half = fade.advance(450L)
        assertEquals(.66f, half, .0001f)
        fade.target(false, 450L)
        assertEquals(half, fade.advance(450L), .0001f)
        assertEquals(1f, fade.advance(1350L), .0001f)
        assertFalse(fade.running)
        fade.target(true, 1400L)
        assertEquals(.32f, fade.advance(2300L), .0001f)
        assertFalse(fade.running)
    }

    @Test fun manualLightChoiceSurvivesRepeatedPlayerUpdatesUntilNextTransition() {
        val lights = CinemaLighting()
        lights.update(true, true)
        assertTrue(lights.dimmed)
        lights.update(true, true, toggle = true)
        lights.update(true, true)
        assertFalse(lights.dimmed)
        lights.update(true, false)
        lights.update(true, false, toggle = true)
        lights.update(true, false)
        assertTrue(lights.dimmed)
        lights.update(true, true)
        lights.update(true, false)
        assertFalse(lights.dimmed)
        lights.update(true, false, toggle = true)
        lights.update(false, false)
        assertFalse(lights.dimmed)
        lights.update(true, true)
        assertTrue(lights.dimmed)
    }

    @Test fun fullyCoveredContactsAreRemovedButPartialContactsRemain() {
        val pair = CinemaGeometry()
        pair.box(0f, 0f, 0f, 2f, 2f, 2f, -1)
        pair.box(2f, 0f, 0f, 2f, 2f, 2f, -1)
        assertEquals(40, pair.buffers().colors.size)
        val partial = CinemaGeometry()
        partial.box(0f, 0f, 0f, 2f, 2f, 2f, -1)
        partial.box(2f, .5f, 0f, 2f, 2f, 2f, -1)
        assertEquals(48, partial.buffers().colors.size)
    }

    @Test fun cinemaMeshWindingFacesInsideRoomAndOutsideSeats() {
        for (inside in listOf(false, true)) for (rounded in listOf(false, true)) {
            if (inside && rounded) continue
            val geometry = CinemaGeometry()
            geometry.box(0f, 0f, 0f, 2f, 4f, 6f, -1, inside = inside, rounded = rounded)
            val data = geometry.buffers()
            fun vector(values: FloatArray, index: Int): Vector3 {
                val base = data.indices[index] * 3
                return Vector3(values[base], values[base + 1], values[base + 2])
            }
            for (i in data.indices.indices step 3) {
                val a = vector(data.positions, i)
                val b = vector(data.positions, i + 1)
                val c = vector(data.positions, i + 2)
                val normal = (b - a).cross(c - a).normalize()
                for (j in i..i+2) assertTrue(normal.dot(vector(data.normals, j)) > 0f)
                assertEquals(inside, normal.dot(a) < 0f)
            }
        }
    }

    @Test fun mirroredStickCorrectionAndThresholdHysteresis() {
        val tuning = ControllerTuning()
        for (side in listOf(-1, 1)) {
            val forward = StickMotion.speed(.8f * side, .6f, side * tuning.angle)
            assertTrue(forward.y > 0f)
            assertEquals(0f, forward.x, .0001f)
            assertTrue(StickMotion.speed(.8f * side, .6f).y == 0f)
        }
        assertFalse(tuning.pressed(.085f, false))
        assertTrue(tuning.pressed(.11f, false))
        assertTrue(tuning.pressed(.085f, true))
        assertFalse(tuning.pressed(.05f, true))
        assertFalse(tuning.copy(threshold = 75).pressed(.6f, false))
        assertTrue(tuning.filterAmount(.01f, .001f) < tuning.filterAmount(.01f, .1f))
        assertEquals(1f, tuning.copy(smoothing = 0).filterAmount(.01f, 0f), .0001f)
    }

    @Test fun hapticsExcludeStickTravelAndTouchBits() {
        val mask = ControllerTuning.tactileButtons
        assertEquals(0, mask and (ButtonBits.ButtonThumbRU or ButtonBits.ButtonThumbRD or
            ButtonBits.ButtonThumbLL or ButtonBits.ButtonThumbLR or ButtonBits.ButtonTriggerLTouch))
        assertTrue(mask and ButtonBits.ButtonThumbRClick != 0)
        assertTrue(mask and ButtonBits.ButtonSqueezeL != 0)
    }

    @Test fun hapticsDefaultToEnabledAndPreserveAnExplicitChoice() {
        assertTrue(ControllerTuning().vibration)
        assertTrue(ControllerTuning.from(emptyMap<String, Any>()).vibration)
        assertTrue(ControllerTuning.from(mapOf("vibration" to true)).vibration)
        assertFalse(ControllerTuning.from(mapOf("vibration" to false)).vibration)
    }

    @Test fun stickSpeedIsLinearOutsideDeadZoneAndReturnsToNeutral() {
        val stick = StickMotion()
        assertTrue(stick.motion(ButtonBits.ButtonThumbRD).y < 0f)
        stick.sample(0f, .0999f)
        assertFalse(stick.active)
        val base = StickMotion.digital(ButtonBits.ButtonThumbRU).y
        for (percent in 10..100) {
            val expected = base * (1f + 2f * (percent - 10) / 90f)
            stick.sample(0f, percent / 100f)
            assertEquals(expected, stick.motion(0).y, .0001f)
            stick.sample(-percent / 100f, 0f)
            assertEquals(-expected, stick.motion(0).x, .0001f)
        }
        stick.sample(0f, 0f)
        assertEquals(StickMotion.neutral, stick.motion(ButtonBits.ButtonThumbRD))
    }

    @Test fun environmentRequiresAllFourButtonsAndFullRelease() {
        val keys = ButtonBits.ButtonTriggerR or ButtonBits.ButtonSqueezeR or
            ButtonBits.ButtonA or ButtonBits.ButtonB
        val shortcut = EnvironmentShortcut()
        for (key in listOf(ButtonBits.ButtonA, ButtonBits.ButtonB,
                ButtonBits.ButtonSqueezeR, ButtonBits.ButtonTriggerR)) {
            assertFalse(shortcut.update(keys xor key))
            assertTrue(shortcut.update(keys))
            shortcut.endFrame(key)
            assertFalse(shortcut.update(keys))
            shortcut.endFrame(0)
        }
    }

    @Test fun recenterKeepsPitchedAndRolledHeadsetAxes() {
        val head = Pose(Vector3(.2f, 1.4f, .4f), Quaternion.fromEuler(-76f, 37f, 50f))
        val screen = Recenter(2.4f, 0f, 0f).pose(head)
        assertEquals(0f, (screen.t - head.t - head.forward() * 2.4f).length(), .0001f)
        assertEquals(0f, (screen.up() - head.up()).length(), .0001f)
    }

    @Test fun recenterUsesEyeLevelAndClockwiseRollAroundTheViewingAxis() {
        val viewer = Pose(Vector3(1f, 2f, 3f), Quaternion.fromEuler(0f, 0f, 22f))
        val anchor = viewer.removePitchAndRoll()
        val level = Recenter(2.4f, 0f, 0f).pose(anchor)
        assertEquals(2f, level.t.y, .0001f)
        assertEquals(5.4f, level.t.z, .0001f)
        assertEquals(1f, level.up().y, .0001f)
        for (pitch in listOf(-30f, 30f)) {
            val pose = Recenter(3f, pitch, 90f).pose(anchor)
            assertEquals(3f, (pose.t - viewer.t).length(), .0001f)
            assertEquals(2f + pitch / 20f, pose.t.y, .0001f)
            assertEquals(1f, pose.up().x, .0001f)
            assertEquals(0f, (pose.t - viewer.t - pose.forward() * 3f).length(), .0001f)
        }
    }

    @Test fun cylinderCenterAndArcStayRegisteredWithTheFlatPicture() {
        val pose = Pose(Vector3(0f, .1f, 2.4f), Quaternion.fromEuler(12f, 50f, 33f))
        for (width in listOf(1.8f, 2.56f, 6f)) {
            val curve = ScreenFrame(pose, width, 1.2f, true)
            val axis = curve.layerPose()
            for (u in listOf(-.5f, 0f, .5f)) {
                val angle = SCREEN_ARC * u
                val mesh = axis * (Vector3(kotlin.math.sin(angle), 0f, kotlin.math.cos(angle)) *
                    (width / SCREEN_ARC))
                assertEquals(0f, (mesh - pose * curve.pointAt(width * u, 0f)).length(), .0001f)
            }
        }
    }

    @Test fun capturedRayRetainsOriginalCoordinatesOutsideEitherEdge() {
        for (curved in listOf(false, true)) {
            val frame = ScreenFrame(Pose(Vector3(0f, 0f, 2.4f)), 2f, 1f, curved)
            for (x in listOf(-1.4f, -.9f, 0f, .9f, 1.4f)) {
                val point = frame.pointAt(x, .25f)
                val hit = requireNotNull(frame.intersect(Pose(Vector3(point.x, point.y, 0f))))
                assertEquals(x, hit.x, .0001f)
                assertEquals(.25f, hit.y, .0001f)
            }
        }
    }

    @Test fun screenSpillFadesToZeroAndAddsToHouseLights() {
        val bands = CinemaSpill.bands
        val atlas = CinemaAtlas(IntArray(4) { 80 }, bands)
        assertEquals(0, CinemaSpill.band(0f))
        assertEquals(bands - 1, CinemaSpill.band(-CinemaHall.roomDepth * .7f))
        assertEquals(bands - 1, CinemaSpill.band(-CinemaHall.roomDepth))
        for (level in listOf(82, 150, 255)) {
            val data = atlas.shade(level, 0xff0000, 100)
            val base = (80 * level + 127) / 255
            assertEquals(minOf(255, base + 186), data.get(0).toInt() and 255)
            var last = 256
            for (band in 0 until bands) {
                val offset = band * 8
                val red = data.get(offset).toInt() and 255
                assertTrue(red <= last)
                assertEquals(base, data.get(offset + 1).toInt() and 255)
                assertEquals(red, data.get(offset + bands * 8).toInt() and 255)
                last = red
            }
            assertEquals(base, last)
        }
    }
}
