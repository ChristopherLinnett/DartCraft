package io.github.christopherlinnett.dartcraft

/**
 * What a Craft plugin answers for a preview of its engine. An engine that can be previewed implements this beside
 * [BridgeEngine], so the object a plugin's starter answers is all the core holds; an engine that does not is
 * refused a preview by name.
 *
 * The core carries a preview's source from Dart to here and never reads it, and passes the request this answers to
 * the engine's own `frame`, or on a GPU feed its `present`, as it is: the plugin alone knows what either holds.
 */
interface PreviewRequests {
    /**
     * The engine request that draws [source] at [seconds] with the content's own alpha and without its background,
     * fitted inside [width] x [height] and never above the content's own pixels, with the content's own pixel
     * size. Called once per frame, off the main thread.
     */
    suspend fun previewParams(
        source: ByteArray,
        seconds: Double,
        width: Int,
        height: Int,
    ): PreviewParams
}

/**
 * One frame's request as the engine's JSON text, [params], and the pixel size of the content it draws,
 * [contentWidth] by [contentHeight], which sets the size the texture has in use.
 */
class PreviewParams(
    val params: String,
    val contentWidth: Int,
    val contentHeight: Int,
)
