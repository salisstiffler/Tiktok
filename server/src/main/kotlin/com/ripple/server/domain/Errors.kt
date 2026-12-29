package com.ripple.server.domain

import io.ktor.http.HttpStatusCode

/**
 * 领域异常基类:由 StatusPages 插件统一映射为 ApiResponse 错误包裹。
 * code 与 docs/ai-knowledge-base/api-spec.md 错误码表保持一致。
 */
sealed class ApiException(
    val code: Int,
    val httpStatus: HttpStatusCode,
    override val message: String,
) : RuntimeException(message)

class BadRequestException(message: String = "bad request") :
    ApiException(1001, HttpStatusCode.BadRequest, message)

class UnauthorizedException(message: String = "unauthenticated") :
    ApiException(1002, HttpStatusCode.Unauthorized, message)

class ForbiddenException(message: String = "forbidden") :
    ApiException(1003, HttpStatusCode.Forbidden, message)

class NotFoundException(message: String = "not found") :
    ApiException(1004, HttpStatusCode.NotFound, message)

class ConflictException(message: String = "conflict") :
    ApiException(1005, HttpStatusCode.Conflict, message)

class RateLimitException(message: String = "rate limited") :
    ApiException(1006, HttpStatusCode.TooManyRequests, message)

class VerificationFailedException(message: String = "verification code invalid or expired") :
    ApiException(2001, HttpStatusCode.Unauthorized, message)

class AccountBanException(message: String = "account banned") :
    ApiException(2002, HttpStatusCode.Forbidden, message)

class UploadSessionExpiredException(message: String = "upload session expired") :
    ApiException(3001, HttpStatusCode.BadRequest, message)

class VideoBlockedException(message: String = "video failed moderation") :
    ApiException(3002, HttpStatusCode.Forbidden, message)

class NotImplementedException(feature: String) :
    ApiException(5001, HttpStatusCode.NotImplemented, "$feature is not implemented in this phase yet")
