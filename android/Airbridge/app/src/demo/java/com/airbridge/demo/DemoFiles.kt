package com.airbridge.demo

import com.airbridge.protocol.FileEntry

/** An invented home folder of the demo Mac, served to the Files tab. */
internal object DemoFiles {

    private const val KB = 1024L
    private const val MB = 1024L * KB
    private const val GB = 1024L * MB
    private const val DAY = 86_400_000L

    private val now = System.currentTimeMillis()

    private sealed interface Node { val name: String }
    private data class Dir(override val name: String, val children: List<Node>) : Node
    private data class Doc(override val name: String, val size: Long, val ageDays: Int, val mime: String) : Node

    private fun pdf(name: String, size: Long, age: Int) = Doc(name, size, age, "application/pdf")
    private fun jpg(name: String, size: Long, age: Int) = Doc(name, size, age, "image/jpeg")

    private val tree = Dir(
        "",
        listOf(
            Dir(
                "Desktop",
                listOf(
                    Doc("Moodboard.png", 6 * MB + 210 * KB, 1, "image/png"),
                    Doc("Interview Questions.txt", 4 * KB, 2, "text/plain"),
                    pdf("Boarding Pass.pdf", 182 * KB, 3),
                )
            ),
            Dir(
                "Documents",
                listOf(
                    Dir("Contracts", listOf(pdf("Studio Lease 2027.pdf", 1 * MB + 300 * KB, 20))),
                    Dir("Design", listOf(Doc("App Icon.sketch", 24 * MB, 9, "application/octet-stream"))),
                    Dir("Travel", listOf(pdf("Lisbon Itinerary.pdf", 640 * KB, 12))),
                    pdf("Q4 Roadmap.pdf", 2 * MB + 400 * KB, 0),
                    pdf("Brand Guidelines.pdf", 18 * MB + 600 * KB, 1),
                    Doc("Budget 2027.xlsx", 312 * KB, 2, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"),
                    Doc("Team Offsite Agenda.docx", 86 * KB, 4, "application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
                    Doc("Pitch Deck.key", 42 * MB + 700 * KB, 6, "application/x-iwork-keynote-sffkey"),
                    Doc("Release Notes.md", 14 * KB, 8, "text/markdown"),
                    Doc("Reading List.txt", 3 * KB, 15, "text/plain"),
                )
            ),
            Dir(
                "Downloads",
                listOf(
                    pdf("Invoice 2026-118.pdf", 96 * KB, 0),
                    Doc("Font Pack.zip", 58 * MB, 1, "application/zip"),
                    jpg("Concert Poster.jpg", 3 * MB + 100 * KB, 2),
                    Doc("Podcast Episode 42.mp3", 71 * MB, 5, "audio/mpeg"),
                    Doc("Project Assets.zip", 1 * GB + 200 * MB, 7, "application/zip"),
                )
            ),
            Dir(
                "Movies",
                listOf(
                    Doc("Product Launch Film.mov", 1 * GB + 816 * MB, 0, "video/quicktime"),
                    Doc("Drone Coastline.mp4", 640 * MB, 10, "video/mp4"),
                )
            ),
            Dir("Music", listOf(Doc("Morning Playlist.m3u", 2 * KB, 30, "audio/x-mpegurl"))),
            Dir(
                "Pictures",
                listOf(
                    Dir("Screenshots", listOf(Doc("Dashboard.png", 1 * MB + 900 * KB, 1, "image/png"))),
                    jpg("Lisbon Sunset.jpg", 4 * MB + 800 * KB, 0),
                    jpg("Alpine Lake.jpg", 5 * MB + 200 * KB, 2),
                    jpg("Lavender Fields.jpg", 3 * MB + 900 * KB, 4),
                    jpg("Desert Dunes.jpg", 6 * MB + 100 * KB, 6),
                    jpg("Northern Lights.jpg", 7 * MB + 400 * KB, 9),
                    jpg("Ocean Waves.jpg", 4 * MB + 300 * KB, 11),
                    jpg("Autumn Forest.jpg", 5 * MB + 600 * KB, 14),
                    jpg("City at Night.jpg", 3 * MB + 700 * KB, 18),
                )
            ),
            Dir("Projects", listOf(Dir("Website", listOf(Doc("index.html", 12 * KB, 3, "text/html"))))),
            pdf("Lisbon Itinerary.pdf", 640 * KB, 12),
            Doc("Notes.txt", 2 * KB, 1, "text/plain"),
        )
    )

    /** The entries of [path], folders first, then by name, as the Mac sorts them by default. */
    fun list(path: String): List<FileEntry> {
        val dir = find(path) ?: return emptyList()
        return dir.children
            .sortedWith(compareBy<Node> { it !is Dir }.thenBy { it.name.lowercase() })
            .map { it.toEntry(path) }
    }

    /** Generated thumbnails for every picture in the tree, keyed by path. */
    fun thumbnails(): Map<String, String> = buildMap {
        fun walk(dir: Dir, path: String) {
            dir.children.forEach { node ->
                val child = join(path, node.name)
                when (node) {
                    is Dir -> walk(node, child)
                    is Doc -> if (node.mime.startsWith("image/") || node.mime.startsWith("video/")) {
                        put(child, DemoImages.thumbnailBase64(node.name))
                    }
                }
            }
        }
        walk(tree, "")
    }

    private fun find(path: String): Dir? {
        var dir = tree
        path.split('/').filter { it.isNotEmpty() }.forEach { segment ->
            dir = dir.children.firstOrNull { it is Dir && it.name == segment } as? Dir ?: return null
        }
        return dir
    }

    private fun Node.toEntry(parent: String): FileEntry = when (this) {
        is Dir -> FileEntry(name, join(parent, name), isDirectory = true, size = 0, modified = now - 3 * DAY, mimeType = "inode/directory")
        is Doc -> FileEntry(name, join(parent, name), isDirectory = false, size = size, modified = now - ageDays * DAY, mimeType = mime)
    }

    private fun join(parent: String, name: String) = if (parent.isEmpty()) name else "$parent/$name"
}
