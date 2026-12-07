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

import io.ballerina.lib.aws.ClientSettings;
import io.ballerina.runtime.api.creators.ValueCreator;
import io.ballerina.runtime.api.utils.StringUtils;
import io.ballerina.runtime.api.values.BMap;
import io.ballerina.runtime.api.values.BString;
import org.junit.jupiter.api.Test;
import software.amazon.awssdk.auth.credentials.AwsBasicCredentials;
import software.amazon.awssdk.auth.credentials.StaticCredentialsProvider;
import software.amazon.awssdk.core.exception.SdkClientException;
import software.amazon.awssdk.regions.Region;
import software.amazon.awssdk.services.s3.S3Client;

import java.util.List;

import static io.ballerina.lib.aws.s3.StubServers.respondWith;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Checks that the shared client settings reach the S3 client built by {@link NativeClientAdaptor}: every test
 * sends a real {@code ListBuckets} request to a local stub that stands in for S3.
 */
class NativeClientAdaptorSettingsTest {

    private static final String TLS_DIR = "src/test/resources/tls/";

    private static final String LIST_BUCKETS_RESPONSE =
            "<ListAllMyBucketsResult xmlns=\"http://s3.amazonaws.com/doc/2006-03-01/\">"
                    + "<Owner><ID>stub</ID><DisplayName>stub</DisplayName></Owner>"
                    + "<Buckets><Bucket><Name>stub-bucket</Name><CreationDate>2026-01-01T00:00:00.000Z"
                    + "</CreationDate></Bucket></Buckets></ListAllMyBucketsResult>";

    private static BMap<BString, Object> map(Object... keyValues) {
        BMap<BString, Object> map = ValueCreator.createMapValue();
        for (int i = 0; i < keyValues.length; i += 2) {
            Object value = keyValues[i + 1];
            map.put(StringUtils.fromString((String) keyValues[i]),
                    value instanceof String s ? StringUtils.fromString(s) : value);
        }
        return map;
    }

    private static S3Client client(String endpoint, ClientSettings settings) {
        return NativeClientAdaptor.createS3Client(Region.US_EAST_1,
                StaticCredentialsProvider.create(AwsBasicCredentials.create("AKIATEST", "secret")),
                map("customEndpoint", endpoint), settings);
    }

    private static String listFirstBucket(String endpoint, ClientSettings settings) {
        try (S3Client client = client(endpoint, settings)) {
            return client.listBuckets().buckets().get(0).name();
        }
    }

    @Test
    void requestGoesThroughTheProxyToTheS3Host() throws Exception {
        try (StubServers.Stub s3 = StubServers.https(respondWith(200, LIST_BUCKETS_RESPONSE));
             StubServers.ConnectProxy proxy = new StubServers.ConnectProxy()) {
            ClientSettings settings = ClientSettings.of(
                    map("host", "127.0.0.1", "port", (long) proxy.port(), "userName", "proxyUser",
                            "password", "proxyPass"),
                    map("cert", TLS_DIR + "server.pem"), null, null, null);
            assertEquals("stub-bucket", listFirstBucket("https://localhost:" + s3.port(), settings));
            assertEquals(List.of("localhost:" + s3.port()), proxy.connectTargets());
            assertTrue(proxy.proxyAuthorizations().get(0).startsWith("Basic "));
        }
    }

    @Test
    void selfSignedEndpointIsRejectedWithoutACert() throws Exception {
        try (StubServers.Stub s3 = StubServers.https(respondWith(200, LIST_BUCKETS_RESPONSE))) {
            assertThrows(SdkClientException.class,
                    () -> listFirstBucket("https://localhost:" + s3.port(), ClientSettings.NONE));
        }
    }

    @Test
    void selfSignedEndpointIsAcceptedWithTheCert() throws Exception {
        try (StubServers.Stub s3 = StubServers.https(respondWith(200, LIST_BUCKETS_RESPONSE))) {
            ClientSettings settings = ClientSettings.of(null, map("cert", TLS_DIR + "server.pem"), null, null,
                    null);
            assertEquals("stub-bucket", listFirstBucket("https://localhost:" + s3.port(), settings));
        }
    }

    @Test
    void unreadableCertFailsWhenTheClientIsBuilt() {
        ClientSettings settings = ClientSettings.of(null, map("cert", "no/such/file.pem"), null, null, null);
        assertThrows(IllegalArgumentException.class, () -> client("https://localhost:1", settings));
    }

    @Test
    void invalidSettingsAreRejectedBeforeAnyRequest() {
        assertThrows(IllegalArgumentException.class,
                () -> ClientSettings.of(map("host", "proxy", "port", 70000L), null, null, null, null));
        assertThrows(IllegalArgumentException.class,
                () -> ClientSettings.of(null, null, ValueCreator.createDecimalValue("-1"), null, null));
        assertThrows(IllegalArgumentException.class,
                () -> ClientSettings.of(null, null, null, map("count", -1L), null));
    }
}
