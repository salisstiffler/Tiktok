package com.ripple.server.services

import com.ripple.server.domain.HashtagDto
import com.ripple.server.domain.PageDto
import com.ripple.server.domain.SearchSuggestDto
import com.ripple.server.domain.UserDto
import com.ripple.server.domain.VideoDto
import com.ripple.server.repositories.SearchRepository
import com.ripple.server.repositories.UserRepository
import com.ripple.server.repositories.VideoRepository

/**
 * 搜索与话题服务(阶段 4):
 * - 视频搜索(描述关键词,热度排序,游标分页)
 * - 用户搜索(username/nickname)
 * - 搜索建议(话题前缀 + 用户)
 * - 话题页 / 热门话题
 */
class SearchService(
    private val search: SearchRepository,
    private val users: UserRepository,
    private val videos: VideoRepository,
    private val feed: FeedService,
) {

    fun searchVideos(query: String, viewerId: Long?, limit: Int, cursor: String?): PageDto<VideoDto> {
        val q = query.trim()
        if (q.isEmpty()) return PageDto(emptyList(), null)
        val (rows, next) = search.searchVideos(q, limit, cursor)
        return PageDto(rows.map { feed.toFullDto(it, viewerId) }, next)
    }

    fun searchUsers(query: String, viewerId: Long?, limit: Int): List<UserDto> {
        val q = query.trim()
        if (q.isEmpty()) return emptyList()
        return users.search(q, limit).map { row ->
            val isFollowed = viewerId != null && viewerId != row.id && users.isFollowing(viewerId, row.id)
            row.toDto(isFollowed)
        }
    }

    /** 搜索建议:话题(最多 5)+ 用户(最多 5),视频标题建议留待全文索引。 */
    fun suggest(query: String, viewerId: Long?): List<SearchSuggestDto> {
        val q = query.trim()
        if (q.isEmpty()) return emptyList()
        val out = mutableListOf<SearchSuggestDto>()
        search.suggestTags(q, 5).forEach { out += SearchSuggestDto("hashtag", it.tag) }
        users.search(q, 5).forEach { out += SearchSuggestDto("user", it.username) }
        return out
    }

    fun tagVideos(tag: String, viewerId: Long?, limit: Int): PageDto<VideoDto> {
        val t = tag.trim().trimStart('#').lowercase()
        if (t.isEmpty()) return PageDto(emptyList(), null)
        val rows = search.videosByTag(t, limit)
        return PageDto(rows.map { feed.toFullDto(it, viewerId) }, null)
    }

    fun popularTags(limit: Int): List<HashtagDto> =
        search.popularTags(limit).map { HashtagDto(it.tag, it.videoCount) }

    /** 发布后挂接话题标签(上传 complete 时调用)。 */
    fun linkHashtags(videoId: Long, description: String) {
        search.extractHashtags(description).forEach { tag ->
            val id = search.upsertHashtag(tag)
            search.linkVideoTag(videoId, id)
        }
    }
}