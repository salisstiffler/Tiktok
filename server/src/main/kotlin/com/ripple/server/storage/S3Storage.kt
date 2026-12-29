package com.ripple.server.storage

import com.ripple.server.config.AppConfig
import com.ripple.server.domain.NotFoundException
import org.slf4j.LoggerFactory
import software.amazon.awssdk.auth.credentials.AwsBasicCredentials
import software.amazon.awssdk.auth.credentials.StaticCredentialsProvider
import software.amazon.awssdk.core.ResponseInputStream
import software.amazon.awssdk.core.sync.RequestBody
import software.amazon.awssdk.http.urlconnection.UrlConnectionHttpClient
import software.amazon.awssdk.regions.Region
import software.amazon.awssdk.services.s3.S3Client
import software.amazon.awssdk.services.s3.S3Configuration
import software.amazon.awssdk.services.s3.model.GetObjectRequest
import software.amazon.awssdk.services.s3.model.HeadObjectRequest
import software.amazon.awssdk.services.s3.model.NoSuchKeyException
import software.amazon.awssdk.services.s3.model.PutObjectRequest
import software.amazon.awssdk.services.s3.model.S3Exception
import software.amazon.awssdk.services.s3.presigner.S3Presigner
import java.io.InputStream
import java.net.URI

/**
 * S3 对象存储封装(AWS SDK v2)。
 * - path-style 寻址,兼容 SeaweedFS / MinIO / 本地 S3 模拟器;
 * - 预签名 PUT 为生产环境"客户端直传"预留(见 [presignedPutUrl]);
 * - 开发/演示默认走服务端中转上传([UploadService]),规避浏览器跨域与预签名过期问题。
 */
class S3Storage(config: AppConfig) {

    private val log = LoggerFactory.getLogger(javaClass)
    val bucket: String = config.s3Bucket

    private val credentials = StaticCredentialsProvider.create(
        AwsBasicCredentials.create(config.s3AccessKey, config.s3SecretKey)
    )

    val s3: S3Client by lazy {
        S3Client.builder()
            .region(Region.of(config.s3Region))
            .credentialsProvider(credentials)
            .endpointOverride(URI.create(config.s3Endpoint))
            .serviceConfiguration(S3Configuration.builder().pathStyleAccessEnabled(true).build())
            .httpClient(UrlConnectionHttpClient.builder().build())
            .build()
    }

    private val presigner: S3Presigner by lazy {
        S3Presigner.builder()
            .region(Region.of(config.s3Region))
            .credentialsProvider(credentials)
            .endpointOverride(URI.create(config.s3Endpoint))
            .serviceConfiguration(S3Configuration.builder().pathStyleAccessEnabled(true).build())
            .build()
    }

    /** 预签名 PUT URL:客户端可直接 PUT 原始字节到对象存储(生产直传用)。 */
    fun presignedPutUrl(key: String, contentType: String): String =
        presigner.presignPutObject { b ->
            b.putObjectRequest(
                PutObjectRequest.builder().bucket(bucket).key(key).contentType(contentType).build()
            )
        }.url().toString()

    /** 流式上传:调用方负责关闭 [data]。 */
    fun putObject(key: String, data: InputStream, length: Long, contentType: String) {
        s3.putObject(
            PutObjectRequest.builder().bucket(bucket).key(key).contentType(contentType).build(),
            RequestBody.fromInputStream(data, length),
        )
        log.debug("S3 putObject {} ({} bytes)", key, length)
    }

    fun putObject(key: String, data: ByteArray, contentType: String) {
        s3.putObject(
            PutObjectRequest.builder().bucket(bucket).key(key).contentType(contentType).build(),
            RequestBody.fromBytes(data),
        )
    }

    /**
     * 下载对象。[range] 形如 "bytes=0-1023";返回流与元数据供代理转发。
     * 对象不存在抛 [NotFoundException];区间非法(S3 返回 416)抛 [NotFoundException] 由路由转 416。
     */
    fun getObject(key: String, range: String? = null): S3Object = try {
        val builder = GetObjectRequest.builder().bucket(bucket).key(key)
        range?.let { builder.range(it) }
        val stream = s3.getObject(builder.build())
        val meta = stream.response()
        S3Object(
            stream = stream,
            contentLength = meta.contentLength() ?: -1L,
            contentType = meta.contentType(),
            contentRange = meta.contentRange(),
            partial = meta.contentRange() != null,
        )
    } catch (e: NoSuchKeyException) {
        throw NotFoundException("object not found: $key")
    } catch (e: S3Exception) {
        if (e.statusCode() == 404) throw NotFoundException("object not found: $key") else throw e
    }

    fun exists(key: String): Boolean = try {
        s3.headObject(HeadObjectRequest.builder().bucket(bucket).key(key).build())
        true
    } catch (e: NoSuchKeyException) {
        false
    } catch (e: S3Exception) {
        if (e.statusCode() == 404) false else throw e
    }

    fun delete(key: String) {
        s3.deleteObject { b -> b.bucket(bucket).key(key) }
    }
}

/** S3 对象下载结果:流 + 元数据(供 /media 代理转发 Range)。 */
data class S3Object(
    val stream: ResponseInputStream<software.amazon.awssdk.services.s3.model.GetObjectResponse>,
    val contentLength: Long,
    val contentType: String?,
    val contentRange: String?,
    val partial: Boolean,
)