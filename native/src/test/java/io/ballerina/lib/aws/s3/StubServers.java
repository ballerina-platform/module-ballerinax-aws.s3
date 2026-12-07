/*
 * Copyright (c) 2026, WSO2 LLC. (http://www.wso2.com).
 *
 * WSO2 LLC. licenses this file to you under the Apache License,
 * Version 2.0 (the "License"); you may not use this file except
 * in compliance with the License.
 * You may obtain a copy of the License at
 *
 *    http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing,
 * software distributed under the License is distributed on an
 * "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
 * KIND, either express or implied. See the License for the
 * specific language governing permissions and limitations
 * under the License.
 */

package io.ballerina.lib.aws.s3;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpHandler;
import com.sun.net.httpserver.HttpServer;
import com.sun.net.httpserver.HttpsConfigurator;
import com.sun.net.httpserver.HttpsServer;

import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;

/**
 * Local HTTP and HTTPS servers that stand in for STS (and for a forward proxy) in the tests. They answer every
 * request with a canned STS response unless a custom handler is given, and record what they received.
 */
public final class StubServers {

    public static final String CALLER_IDENTITY_RESPONSE =
            "<GetCallerIdentityResponse xmlns=\"https://sts.amazonaws.com/doc/2011-06-15/\">"
                    + "<GetCallerIdentityResult><Arn>arn:aws:iam::111111111111:user/test</Arn>"
                    + "<UserId>TESTUSER</UserId><Account>111111111111</Account></GetCallerIdentityResult>"
                    + "<ResponseMetadata><RequestId>stub</RequestId></ResponseMetadata>"
                    + "</GetCallerIdentityResponse>";

    public static final String ASSUME_ROLE_RESPONSE =
            "<AssumeRoleResponse xmlns=\"https://sts.amazonaws.com/doc/2011-06-15/\"><AssumeRoleResult>"
                    + "<Credentials><AccessKeyId>ASIASTUBPROXIED</AccessKeyId>"
                    + "<SecretAccessKey>stubSecret</SecretAccessKey><SessionToken>stubToken</SessionToken>"
                    + "<Expiration>2099-01-01T00:00:00Z</Expiration></Credentials></AssumeRoleResult>"
                    + "<ResponseMetadata><RequestId>stub</RequestId></ResponseMetadata></AssumeRoleResponse>";

    private StubServers() {
    }

    /**
     * A started server plus a log of the requests it received.
     */
    public static final class Stub implements AutoCloseable {
        private final HttpServer server;
        private final List<String> requestUris = new CopyOnWriteArrayList<>();
        private final List<String> proxyAuthorizations = new CopyOnWriteArrayList<>();
        private final List<String> hostHeaders = new CopyOnWriteArrayList<>();
        private final AtomicInteger requests = new AtomicInteger();

        private Stub(HttpServer server, HttpHandler handler) {
            this.server = server;
            server.createContext("/", exchange -> {
                requests.incrementAndGet();
                requestUris.add(exchange.getRequestURI().toString());
                hostHeaders.add(String.valueOf(exchange.getRequestHeaders().getFirst("Host")));
                proxyAuthorizations.add(String.valueOf(exchange.getRequestHeaders().getFirst("Proxy-Authorization")));
                try (InputStream in = exchange.getRequestBody()) {
                    in.readAllBytes();
                }
                handler.handle(exchange);
            });
            server.setExecutor(Executors.newCachedThreadPool(r -> {
                Thread t = new Thread(r, "stub-server");
                t.setDaemon(true);
                return t;
            }));
            server.start();
        }

        public int port() {
            return server.getAddress().getPort();
        }

        public int requestCount() {
            return requests.get();
        }

        /**
         * Request targets as seen by the server: absolute URIs when it was used as a forward proxy.
         */
        public List<String> requestUris() {
            return requestUris;
        }

        public List<String> hostHeaders() {
            return hostHeaders;
        }

        public List<String> proxyAuthorizations() {
            return proxyAuthorizations;
        }

        @Override
        public void close() {
            server.stop(0);
        }
    }

    /**
     * A minimal HTTP CONNECT proxy: it records the CONNECT requests and tunnels the bytes to the requested host
     * and port, as a real forward proxy does for HTTPS.
     */
    public static final class ConnectProxy implements AutoCloseable {
        private final ServerSocket serverSocket;
        private final List<String> connectTargets = new CopyOnWriteArrayList<>();
        private final List<String> proxyAuthorizations = new CopyOnWriteArrayList<>();

        public ConnectProxy() throws IOException {
            serverSocket = new ServerSocket(0, 50, InetAddress.getLoopbackAddress());
            Thread acceptor = new Thread(this::acceptLoop, "stub-connect-proxy");
            acceptor.setDaemon(true);
            acceptor.start();
        }

        public int port() {
            return serverSocket.getLocalPort();
        }

        /**
         * The {@code host:port} of every CONNECT request.
         */
        public List<String> connectTargets() {
            return connectTargets;
        }

        public List<String> proxyAuthorizations() {
            return proxyAuthorizations;
        }

        private void acceptLoop() {
            while (!serverSocket.isClosed()) {
                try {
                    Socket client = serverSocket.accept();
                    Thread handler = new Thread(() -> tunnel(client), "stub-connect-tunnel");
                    handler.setDaemon(true);
                    handler.start();
                } catch (IOException e) {
                    return;
                }
            }
        }

        private void tunnel(Socket client) {
            try (client) {
                InputStream in = client.getInputStream();
                String requestLine = readLine(in);
                String auth = null;
                for (String line = readLine(in); !line.isEmpty(); line = readLine(in)) {
                    if (line.regionMatches(true, 0, "Proxy-Authorization:", 0, 20)) {
                        auth = line.substring(20).trim();
                    }
                }
                String[] parts = requestLine.split(" ");
                if (!"CONNECT".equals(parts[0])) {
                    client.getOutputStream().write("HTTP/1.1 405 Method Not Allowed\r\n\r\n".getBytes());
                    return;
                }
                connectTargets.add(parts[1]);
                proxyAuthorizations.add(String.valueOf(auth));
                int colon = parts[1].lastIndexOf(':');
                try (Socket target = new Socket(parts[1].substring(0, colon),
                        Integer.parseInt(parts[1].substring(colon + 1)))) {
                    client.getOutputStream().write("HTTP/1.1 200 Connection established\r\n\r\n".getBytes());
                    client.getOutputStream().flush();
                    Thread upstream = new Thread(() -> pipe(client, target));
                    upstream.setDaemon(true);
                    upstream.start();
                    pipe(target, client);
                }
            } catch (IOException ignored) {
                // the client went away
            }
        }

        private static void pipe(Socket from, Socket to) {
            try {
                from.getInputStream().transferTo(to.getOutputStream());
                to.shutdownOutput();
            } catch (IOException ignored) {
                // the peer closed the connection
            }
        }

        private static String readLine(InputStream in) throws IOException {
            StringBuilder line = new StringBuilder();
            for (int c = in.read(); c != -1 && c != '\n'; c = in.read()) {
                if (c != '\r') {
                    line.append((char) c);
                }
            }
            return line.toString();
        }

        @Override
        public void close() throws IOException {
            serverSocket.close();
        }
    }

    public static HttpHandler respondWith(int status, String body) {
        return exchange -> respond(exchange, status, body);
    }

    public static void respond(HttpExchange exchange, int status, String body) throws IOException {
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().add("Content-Type", "text/xml");
        exchange.sendResponseHeaders(status, bytes.length);
        try (var out = exchange.getResponseBody()) {
            out.write(bytes);
        }
    }

    public static Stub http(HttpHandler handler) throws IOException {
        return new Stub(HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0), handler);
    }

    /**
     * An HTTPS server using the test certificate ({@code CN=localhost}, SAN {@code DNS:localhost}).
     */
    public static Stub https(HttpHandler handler) throws Exception {
        KeyStore keyStore = KeyStore.getInstance("PKCS12");
        try (InputStream in = StubServers.class.getResourceAsStream("/tls/server.p12")) {
            keyStore.load(in, "changeit".toCharArray());
        }
        KeyManagerFactory kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        kmf.init(keyStore, "changeit".toCharArray());
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(kmf.getKeyManagers(), null, null);
        HttpsServer server = HttpsServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0);
        server.setHttpsConfigurator(new HttpsConfigurator(context));
        return new Stub(server, handler);
    }
}
