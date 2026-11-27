package com.airbridge.ui.components

import androidx.compose.material3.toPath
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Matrix
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.graphics.shapes.Morph
import androidx.graphics.shapes.RoundedPolygon

/**
 * Two paths and a matrix reused by the frames of one running morph, so a
 * spring does not allocate a new Path and Matrix on every frame. The paths
 * alternate: the outline handed out for the previous frame stays intact while
 * the next one is built, and each frame's outline is a different object.
 */
class MorphPathCache {
    private val paths = arrayOf(Path(), Path())
    private var next = 0
    internal val matrix = Matrix()

    internal fun nextPath(): Path = paths[next].also {
        next = 1 - next
        it.rewind()
    }
}

/**
 * One frame of a [Morph] as a [Shape]. A value, not a holder of a changing
 * progress: two instances with the same morph, progress and rotation are
 * equal, so the layer only rebuilds its outline when one of them changes.
 * [cache] only supplies the reusable buffers and is not part of equality.
 *
 * The morph's polygons live in the unit square (MaterialShapes are already
 * normalized); the outline scales them to the layout size and turns them by
 * [rotation] degrees around the centre.
 */
class MorphShape(
    private val morph: Morph,
    private val progress: Float,
    private val rotation: Float = 0f,
    private val cache: MorphPathCache? = null,
) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val path = morph.toPath(progress, cache?.nextPath() ?: Path())
        val matrix = cache?.matrix?.apply { reset() } ?: Matrix()
        matrix.apply {
            scale(size.width, size.height)
            translate(0.5f, 0.5f)
            rotateZ(rotation)
            translate(-0.5f, -0.5f)
        }
        path.transform(matrix)
        return Outline.Generic(path)
    }

    override fun equals(other: Any?): Boolean =
        other is MorphShape && other.morph === morph && other.progress == progress && other.rotation == rotation

    override fun hashCode(): Int = 31 * (31 * morph.hashCode() + progress.hashCode()) + rotation.hashCode()
}

/** A [Morph] from [from] to [to], built once: matching the two outlines is expensive. */
@Composable
fun rememberMorph(from: RoundedPolygon, to: RoundedPolygon): Morph = remember(from, to) { Morph(from, to) }

/**
 * Clips to [morph] at the progress [progress] returns, read inside the layer
 * so a running spring never recomposes. A spring that overshoots past 0..1
 * does not extrapolate the curves (they would fold); the excess becomes a
 * slight scale instead, which reads as one elastic squeeze.
 */
fun Modifier.morphClip(morph: Morph, progress: () -> Float, rotation: () -> Float = { 0f }): Modifier {
    // One set of buffers per modifier instance; the modifier is only rebuilt
    // on recomposition, never per frame.
    val cache = MorphPathCache()
    return graphicsLayer {
        val raw = progress()
        val clamped = raw.coerceIn(0f, 1f)
        shape = MorphShape(morph, clamped, rotation(), cache)
        clip = true
        val over = 1f + (raw - clamped) * 0.5f
        scaleX = over
        scaleY = over
    }
}
