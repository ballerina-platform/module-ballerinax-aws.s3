// Copyright (c) 2026 WSO2 LLC. (http://www.wso2.com).
//
// WSO2 LLC. licenses this file to you under the Apache License,
// Version 2.0 (the "License"); you may not use this file except
// in compliance with the License.
// You may obtain a copy of the License at
//
// http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing,
// software distributed under the License is distributed on an
// "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
// KIND, either express or implied.  See the License for the
// specific language governing permissions and limitations
// under the License.

// Client settings tests against a local self-signed HTTPS stub S3; the proxy tunnel is covered in native/src/test.

import ballerina/http;
import ballerina/test;
import ballerinax/aws;

const int STUB_S3_PORT = 28443;
const string STUB_S3_URL = "https://localhost:28443";
const string STUB_CERT = "tests/resources/server.pem";

const string LIST_BUCKETS_XML = string `<ListAllMyBucketsResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
    <Owner><ID>stub</ID><DisplayName>stub</DisplayName></Owner>
    <Buckets><Bucket><Name>stub-bucket</Name><CreationDate>2026-01-01T00:00:00.000Z</CreationDate></Bucket></Buckets>
</ListAllMyBucketsResult>`;

listener http:Listener stubS3Listener = new (STUB_S3_PORT, secureSocket = {
    key: {path: "tests/resources/server.p12", password: "changeit"}
});

service / on stubS3Listener {
    resource function get .() returns http:Response {
        http:Response response = new;
        response.setPayload(LIST_BUCKETS_XML, "application/xml");
        return response;
    }
}

function newStubClient(aws:ClientSecureSocket? secureSocket = ()) returns Client|error {
    return new ({
        region: aws:US_EAST_1,
        auth: {accessKeyId: "AKIATEST", secretAccessKey: "secret"},
        endpoint: {customEndpoint: STUB_S3_URL},
        secureSocket
    });
}

@test:Config {groups: ["client-settings"]}
function testSelfSignedEndpointRejectedWithoutCert() returns error? {
    Client s3 = check newStubClient();
    Bucket[]|Error result = s3->listBuckets();
    test:assertTrue(result is Error, "a self-signed certificate must not be trusted by default");
    check s3.close();
}

@test:Config {groups: ["client-settings"]}
function testSelfSignedEndpointAcceptedWithCert() returns error? {
    Client s3 = check newStubClient({cert: STUB_CERT});
    Bucket[] buckets = check s3->listBuckets();
    test:assertEquals(buckets.length(), 1);
    test:assertEquals(buckets[0].name, "stub-bucket");
    check s3.close();
}

@test:Config {groups: ["client-settings"]}
function testSelfSignedEndpointAcceptedWithTlsDisabled() returns error? {
    Client s3 = check newStubClient({enable: false});
    Bucket[] buckets = check s3->listBuckets();
    test:assertEquals(buckets.length(), 1);
    check s3.close();
}

@test:Config {groups: ["client-settings"]}
function testSelfSignedEndpointAcceptedWithTrustStore() returns error? {
    Client s3 = check newStubClient({cert: {path: "tests/resources/server.p12", password: "changeit"}});
    Bucket[] buckets = check s3->listBuckets();
    test:assertEquals(buckets.length(), 1);
    check s3.close();
}

@test:Config {groups: ["client-settings"]}
function testAllSettingsAcceptedAtInit() returns error? {
    Client s3 = check new ({
        region: aws:US_EAST_1,
        auth: {accessKeyId: "AKIATEST", secretAccessKey: "secret"},
        proxy: {host: "proxy.internal", port: 3128, userName: "user", password: "pass"},
        secureSocket: {cert: STUB_CERT},
        timeout: 30,
        retryConfig: {count: 3, interval: 0.5, maxWaitInterval: 10, statusCodes: [503]},
        poolConfig: {maxActiveConnections: 20, waitTime: 5, minEvictableIdleTime: 60}
    });
    check s3.close();
}

@test:Config {groups: ["client-settings"]}
function testCredentialProviderConfigAcceptedAtInit() returns error? {
    Client s3 = check new ({
        region: aws:US_EAST_1,
        auth: {accessKeyId: "AKIATEST", secretAccessKey: "secret"},
        proxy: {host: "proxy.internal", port: 3128},
        credentialProviderConfig: {
            secureSocket: {cert: STUB_CERT},
            timeout: 5,
            retryConfig: {count: 1}
        }
    });
    check s3.close();
}

@test:Config {groups: ["client-settings"]}
function testServiceCallsIgnoreCredentialProviderConfig() returns error? {
    // The override's TLS settings are not used for S3: without its own cert the self-signed stub is rejected
    Client s3 = check new ({
        region: aws:US_EAST_1,
        auth: {accessKeyId: "AKIATEST", secretAccessKey: "secret"},
        endpoint: {customEndpoint: STUB_S3_URL},
        credentialProviderConfig: {secureSocket: {cert: STUB_CERT}}
    });
    Bucket[]|Error buckets = s3->listBuckets();
    test:assertTrue(buckets is Error, "the S3 call must not use the credential provider's TLS settings");
    check s3.close();
}

@test:Config {groups: ["client-settings"]}
function testInvalidCredentialProviderConfigFailsAtInit() {
    Client|Error result = new ({
        region: aws:US_EAST_1,
        auth: {accessKeyId: "AKIATEST", secretAccessKey: "secret"},
        credentialProviderConfig: {timeout: 0}
    });
    test:assertTrue(result is Error, "an invalid credentialProviderConfig must fail at init");
}

@test:Config {groups: ["client-settings"]}
function testInvalidProxyPortFailsAtInit() {
    Client|Error result = new ({
        region: aws:US_EAST_1,
        auth: {accessKeyId: "AKIATEST", secretAccessKey: "secret"},
        proxy: {host: "proxy.internal", port: 70000}
    });
    test:assertTrue(result is Error, "an invalid proxy port must fail at init");
}

@test:Config {groups: ["client-settings"]}
function testMissingCertFileFailsAtInit() {
    Client|Error result = new ({
        region: aws:US_EAST_1,
        auth: {accessKeyId: "AKIATEST", secretAccessKey: "secret"},
        secureSocket: {cert: "tests/resources/no-such-cert.pem"}
    });
    test:assertTrue(result is Error, "an unreadable certificate must fail at init");
}

@test:Config {groups: ["client-settings"]}
function testNonPositiveTimeoutFailsAtInit() {
    Client|Error result = new ({
        region: aws:US_EAST_1,
        auth: {accessKeyId: "AKIATEST", secretAccessKey: "secret"},
        timeout: -1
    });
    test:assertTrue(result is Error, "a negative timeout must fail at init");
}

@test:Config {groups: ["client-settings"]}
function testNegativeRetryCountFailsAtInit() {
    Client|Error result = new ({
        region: aws:US_EAST_1,
        auth: {accessKeyId: "AKIATEST", secretAccessKey: "secret"},
        retryConfig: {count: -1}
    });
    test:assertTrue(result is Error, "a negative retry count must fail at init");
}
