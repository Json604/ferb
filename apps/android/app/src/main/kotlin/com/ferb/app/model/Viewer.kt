package com.ferb.app.model

/**
 * A thing tapped in the chat, open in the chat's own viewer (the owner, 2026-12-05: "a smooth curved box on the chat
 * view only, whatever size the chat is - inside it ... i wanna see every sent/attached all"). What it is decides
 * where its bytes come from: a picture FERB showed by its id, a file of his message by its path on the Mac, a file a
 * task made by its task and place (PHN-535), a file this phone still holds, a paste's own words, a link's page.
 */
sealed interface Viewing {
    val name: String

    /** A picture in FERB's answer (e3 §10c): its bytes are the chat's, by id. */
    data class Picture(val id: String, override val name: String) : Viewing

    /** A file he gave with a message, on the Mac at [path]; [closed]: a key place's (its own fingerprint, PHN-121). */
    data class MacFile(
        val path: String,
        override val name: String,
        val size: Long = 0,
        val pages: Int? = null,
        val closed: Boolean = false,
        val gone: Boolean = false,
    ) : Viewing

    /** A file a finished task made, on its result card: fetched by the task and its place, never a path (PHN-535). */
    data class TaskFile(val taskId: String, val index: Int, override val name: String, val detail: String? = null) : Viewing

    /** A file this phone still holds (his message while its files go): read where it is. */
    data class Held(val path: String, override val name: String, val size: Long = 0) : Viewing

    /** A paste he gave: its whole words. */
    data class Pasted(val text: String, override val name: String) : Viewing

    /** A pasted address: its page as the Mac read it. */
    data class Link(val url: String, override val name: String) : Viewing
}

/** How the viewer shows a file, by its name: what the phone can draw itself, else its name with Open with. */
enum class ViewKind {
    PICTURE, VIDEO, PDF, TEXT, OTHER;

    /** Whether the viewer draws it (and so fetches it when it opens). */
    val draws: Boolean get() = this != OTHER

    companion object {
        private val pictures = setOf("png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp")
        private val videos = setOf("mp4", "m4v", "mov", "webm", "3gp", "mkv")
        private val texts = setOf(
            "txt", "md", "markdown", "csv", "tsv", "json", "log", "xml", "yaml", "yml", "toml", "ini", "conf", "cfg",
            "html", "htm", "css", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "swift", "kt", "kts", "java", "c",
            "h", "cpp", "hpp", "m", "sh", "zsh", "bash", "sql", "srt", "vtt", "tex",
        )

        fun of(name: String): ViewKind = when (name.substringAfterLast('.', "").lowercase()) {
            in pictures -> PICTURE
            in videos -> VIDEO
            "pdf" -> PDF
            in texts -> TEXT
            else -> OTHER
        }
    }
}

/**
 * What the viewer has open: the thing, and the transfer bringing its bytes when it is a file of the Mac ([key]);
 * [started]: the viewer began that transfer, so closing the viewer stops it if it is still under way.
 */
data class ViewerState(val what: Viewing, val key: String? = null, val started: Boolean = false)
