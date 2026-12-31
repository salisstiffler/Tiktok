import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Feed 并发压测器(阶段 9 压测与容量规划)。
 *
 * 自注册一个唯一测试账号并登录取 access token,然后以 N 个并发线程持续请求
 * GET /api/v1/feed/for-you?limit=10,统计吞吐量(req/s)与延迟分位数(p50/p90/p95/p99)。
 * 无任何第三方依赖,Java 11+ 单文件即可运行:
 *
 *   java server/tools/FeedLoadTest.java [baseUrl] [durationSec] [concurrency]
 *   例: java server/tools/FeedLoadTest.java http://127.0.0.1:18080 15 30
 */
public class FeedLoadTest {

    static final HttpClient CLIENT = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(5))
            .executor(Executors.newFixedThreadPool(256))
            .build();

    public static void main(String[] args) throws Exception {
        String base = args.length > 0 ? args[0] : "http://127.0.0.1:18080";
        int durationSec = args.length > 1 ? Integer.parseInt(args[1]) : 15;
        int concurrency = args.length > 2 ? Integer.parseInt(args[2]) : 30;

        // 1) 注册唯一账号 + 登录 -> accessToken
        String email = "e2e-load-" + System.currentTimeMillis() + "@ripple.dev";
        String password = "Test1234!";
        String regResp = post(base + "/api/v1/auth/register",
                "{\"email\":\"" + email + "\",\"password\":\"" + password + "\"}", null);
        System.out.println("register  : " + truncate(regResp));

        String loginResp = post(base + "/api/v1/auth/login",
                "{\"identifier\":\"" + email + "\",\"password\":\"" + password + "\"}", null);
        Matcher m = Pattern.compile("\"accessToken\"\\s*:\\s*\"([^\"]+)\"").matcher(loginResp);
        if (!m.find()) {
            System.out.println("FATAL: no accessToken in login response: " + truncate(loginResp));
            System.exit(1);
        }
        String token = m.group(1);
        System.out.printf("token     : ok (user=%s)%n", email);
        System.out.printf("load test : concurrency=%d duration=%ds target=/api/v1/feed/for-you%n%n",
                concurrency, durationSec);

        String feedUrl = base + "/api/v1/feed/for-you?limit=10";
        AtomicLong okCount = new AtomicLong();
        AtomicLong errorCount = new AtomicLong();
        ConcurrentLinkedQueue<Long> latencies = new ConcurrentLinkedQueue<>();

        ExecutorService pool = Executors.newFixedThreadPool(concurrency);
        CountDownLatch startGate = new CountDownLatch(1);
        CountDownLatch doneGate = new CountDownLatch(concurrency);
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(durationSec);

        for (int i = 0; i < concurrency; i++) {
            pool.submit(() -> {
                try {
                    startGate.await();
                    while (System.nanoTime() < deadline) {
                        long t0 = System.nanoTime();
                        try {
                            HttpRequest req = HttpRequest.newBuilder(URI.create(feedUrl))
                                    .timeout(Duration.ofSeconds(10))
                                    .header("Authorization", "Bearer " + token)
                                    .GET().build();
                            HttpResponse<Void> resp = CLIENT.send(req, HttpResponse.BodyHandlers.discarding());
                            latencies.add(System.nanoTime() - t0);
                            if (resp.statusCode() == 200) okCount.incrementAndGet();
                            else errorCount.incrementAndGet();
                        } catch (Exception e) {
                            latencies.add(System.nanoTime() - t0);
                            errorCount.incrementAndGet();
                        }
                    }
                } catch (InterruptedException ie) {
                    Thread.currentThread().interrupt();
                } finally {
                    doneGate.countDown();
                }
            });
        }

        long wallStart = System.currentTimeMillis();
        startGate.countDown();
        doneGate.await();
        long wallMs = Math.max(1, System.currentTimeMillis() - wallStart);
        pool.shutdown();

        List<Long> lats = new ArrayList<>(latencies);
        Collections.sort(lats);
        int n = lats.size();
        double rps = n * 1000.0 / wallMs;

        System.out.println("==== FeedLoadTest result ====");
        System.out.printf("duration    : %.1f s%n", wallMs / 1000.0);
        System.out.printf("requests    : %d%n", n);
        System.out.printf("ok / errors : %d / %d%n", okCount.get(), errorCount.get());
        System.out.printf("throughput  : %.1f req/s%n", rps);
        if (n > 0) {
            System.out.printf("latency ms  : min=%.1f p50=%.1f p90=%.1f p95=%.1f p99=%.1f max=%.1f%n",
                    ms(lats.get(0)), ms(pct(lats, 50)), ms(pct(lats, 90)),
                    ms(pct(lats, 95)), ms(pct(lats, 99)), ms(lats.get(n - 1)));
        }
        System.exit(errorCount.get() > 0 ? 2 : 0);
    }

    static double ms(long nanos) { return nanos / 1_000_000.0; }

    static long pct(List<Long> sorted, int p) {
        if (sorted.isEmpty()) return 0;
        int idx = (int) Math.ceil(p / 100.0 * sorted.size()) - 1;
        if (idx < 0) idx = 0;
        if (idx >= sorted.size()) idx = sorted.size() - 1;
        return sorted.get(idx);
    }

    static String truncate(String s) { return s.length() > 120 ? s.substring(0, 120) + "..." : s; }

    static String post(String url, String body, String token) throws Exception {
        HttpRequest.Builder b = HttpRequest.newBuilder(URI.create(url))
                .timeout(Duration.ofSeconds(10))
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(body));
        if (token != null) b.header("Authorization", "Bearer " + token);
        return CLIENT.send(b.build(), HttpResponse.BodyHandlers.ofString()).body();
    }
}