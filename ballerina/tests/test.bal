// Copyright (c) 2025 WSO2 LLC. (http://www.wso2.com).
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

import ballerina/http;
import ballerina/io;
import ballerina/random;
import ballerina/test;
import ballerinax/aws;
import ballerinax/aws.auth;

type PersonRecord record {|
    string name;
    int age;
    string city;
|};

type XmlPersonRecord record {|
    string name;
    string age;
    string city;
|};

type CsvPersonRecord record {|
    string name;
    string age;
    string city;
|};

// Test-specific constants
const fileName = "test.txt";
const fileName2 = "test2.txt";
const fileFromPath = "test_from_file.txt";
byte[] content = "Sample content".toBytes();
string uploadId = "";
int[] partNumbers = [];
string[] etags = [];

@test:Config {}
isolated function testInitUsingStaticAuth() returns error? {
    if accessKeyId == "" {
        return;
    }
    ConnectionConfig connectionConfig = {
        region: awsRegion,
        auth: staticAuth
    };
    Client _ = check new (connectionConfig);
}

@test:Config {
    enable: false
}
isolated function testInitUsingProfileAuth() returns error? {
    ConnectionConfig connectionConfig = {
        region: awsRegion,
        auth: profileAuth
    };
    Client _ = check new (connectionConfig);
}

@test:Config {
    enable: true
}
isolated function testInitUsingDefaultCredentials() returns error? {
    ConnectionConfig connectionConfig = {
        region: awsRegion,
        auth: auth:DEFAULT_CREDENTIALS
    };
    Client _ = check new (connectionConfig);
}

// Set before the integration bucket is created, so the suite cleanup calls AWS only when a bucket may exist. It is set
// before the call, so a bucket created by AWS whose response was lost is still cleaned up (the cleanup ignores errors)
boolean testBucketCreationAttempted = false;

@test:Config {}
function testCreateBucket() returns error? {
    CreateBucketConfig bucketConfig = {acl: PRIVATE};
    testBucketCreationAttempted = true;
    error? result = s3Client->createBucket(testBucketName, bucketConfig);
    test:assertTrue(result !is error);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testCreateObjectWithMetadata() returns error? {
    map<string> metadata = {
        "Description": "This is a text file",
        "Language": "English"
    };
    PutObjectConfig putConfig = {metadata: metadata};
    _ = check s3Client->putObject(testBucketName, fileName, content, putConfig);

    PresignedUrlConfig urlConfig = {expirationMinutes: 60, httpMethod: "GET"};
    string url = check s3Client->createPresignedUrl(testBucketName, fileName, urlConfig);
    http:Client httpClient = check new (url);
    // Use Range header as we only need to check headers
    http:Response httpResponse = check httpClient->get("", {"Range": "bytes=0-0"});
    test:assertEquals(httpResponse.getHeader("x-amz-meta-Description"), "This is a text file", "Metadata mismatch");
    test:assertEquals(httpResponse.getHeader("x-amz-meta-Language"), "English", "Metadata mismatch");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testListBuckets() returns error? {
    Bucket[] response = check s3Client->listBuckets();
    test:assertTrue(response.length() > 0, msg = "No buckets found");
    
    // Verify the bucket we created exists in the list
    boolean foundTestBucket = false;
    foreach Bucket bucket in response {
        test:assertTrue(bucket.name.length() > 0, msg = "Bucket name should not be empty");
        if bucket.name == testBucketName {
            foundTestBucket = true;
            // Verify creationDate is populated
            test:assertTrue(bucket.creationDate.length() > 0, msg = "Bucket creation date should not be empty");
        }
    }
    test:assertTrue(foundTestBucket, msg = "Test bucket should be in the list");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testCreateObject() returns error? {
    check s3Client->putObject(testBucketName, fileName, content);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectFromFile() returns error? {
    
    // Create a temporary file with test content
    string tempFilePath = "./target/temp/resources/temp_upload_file.txt";
    string fileContent = "Content uploaded from file";
    check io:fileWriteString(tempFilePath, fileContent);
    
    // Upload the file to S3
    check s3Client->putObjectFromFile(testBucketName, fileFromPath, tempFilePath);
    
    // Verify by downloading and checking content
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, fileFromPath);
    record {|byte[] value;|}? chunk = check response.next();
    if chunk is record {|byte[] value;|} {
        string downloadedContent = check string:fromBytes(chunk.value);
        test:assertEquals(downloadedContent, fileContent, "Uploaded file content mismatch");
    } else {
        test:assertFail("Failed to read uploaded file content");
    }
    check response.close();
    
    // Clean up: delete the uploaded object and temp file
    check s3Client->deleteObject(testBucketName, fileFromPath);
    check io:fileWriteString(tempFilePath, "");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectFromFileWithMetadata() returns error? {
    
    // Create a temporary file with test content
    string tempFilePath = "./target/temp/resources/temp_upload_file_meta.txt";
    string fileContent = "Content with metadata";
    check io:fileWriteString(tempFilePath, fileContent);
    
    // Upload with metadata
    map<string> metadata = {
        "Author": "TestUser",
        "Category": "Test"
    };
    PutObjectConfig putConfig = {metadata: metadata};
    check s3Client->putObjectFromFile(testBucketName, fileFromPath, tempFilePath, putConfig);
    
    // Verify metadata via presigned URL
    PresignedUrlConfig urlConfig = {expirationMinutes: 60, httpMethod: "GET"};
    string url = check s3Client->createPresignedUrl(testBucketName, fileFromPath, urlConfig);
    http:Client httpClient = check new (url);
    http:Response httpResponse = check httpClient->get("", {"Range": "bytes=0-0"});
    test:assertEquals(httpResponse.getHeader("x-amz-meta-Author"), "TestUser", "Metadata mismatch");
    test:assertEquals(httpResponse.getHeader("x-amz-meta-Category"), "Test", "Metadata mismatch");
    
    // Clean up
    check s3Client->deleteObject(testBucketName, fileFromPath);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectFromFileWithInvalidPath() returns error? {
    error? result = s3Client->putObjectFromFile(testBucketName, "invalid.txt", "/non/existent/path/file.txt");
    test:assertTrue(result is error, msg = "Expected an error for non-existent file path");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithStringContent() returns error? {
    string objectKey = "test_string_content.txt";
    string stringContent = "This is a string content for S3 upload";
    
    // Upload string content
    check s3Client->putObject(testBucketName, objectKey, stringContent);
    
    // Verify by downloading and checking content
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);
    record {|byte[] value;|}? chunk = check response.next();
    if chunk is record {|byte[] value;|} {
        string downloadedContent = check string:fromBytes(chunk.value);
        test:assertEquals(downloadedContent, stringContent, "String content mismatch");
    } else {
        test:assertFail("Failed to read uploaded string content");
    }
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithXmlContent() returns error? {
    string objectKey = "test_xml_content.xml";
    xml xmlContent = xml `<root><message>Hello from XML</message><id>123</id></root>`;
    
    // Upload XML content
    check s3Client->putObject(testBucketName, objectKey, xmlContent);
    
    // Verify by downloading and checking content
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);
    record {|byte[] value;|}? chunk = check response.next();
    if chunk is record {|byte[] value;|} {
        string downloadedContent = check string:fromBytes(chunk.value);
        test:assertEquals(downloadedContent, xmlContent.toString(), "XML content mismatch");
    } else {
        test:assertFail("Failed to read uploaded XML content");
    }
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithJsonContent() returns error? {
    string objectKey = "test_json_content.json";
    json jsonContent = {
        "name": "Test Object",
        "type": "JSON",
        "value": 42,
        "nested": {
            "key": "value"
        }
    };
    
    // Upload JSON content
    check s3Client->putObject(testBucketName, objectKey, jsonContent);
    
    // Verify by downloading and checking content
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);
    record {|byte[] value;|}? chunk = check response.next();
    if chunk is record {|byte[] value;|} {
        string downloadedContent = check string:fromBytes(chunk.value);
        test:assertEquals(downloadedContent, jsonContent.toJsonString(), "JSON content mismatch");
    } else {
        test:assertFail("Failed to read uploaded JSON content");
    }
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithByteArrayContent() returns error? {
    string objectKey = "test_byte_array_content.bin";
    byte[] byteContent = [72, 101, 108, 108, 111, 32, 87, 111, 114, 108, 100]; // "Hello World" in bytes
    
    // Upload byte array content
    check s3Client->putObject(testBucketName, objectKey, byteContent);
    
    // Verify by downloading and checking content
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);
    record {|byte[] value;|}? chunk = check response.next();
    if chunk is record {|byte[] value;|} {
        test:assertEquals(chunk.value, byteContent, "Byte array content mismatch");
    } else {
        test:assertFail("Failed to read uploaded byte array content");
    }
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithRecordContent() returns error? {
    string objectKey = "test_record_put.json";
    PersonRecord person = {name: "Alice", age: 30, city: "NY"};
    check s3Client->putObject(testBucketName, objectKey, person);
    PersonRecord response = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(response, person, "Record content mismatch");
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithRecordContentAsXml() returns error? {
    string objectKey = "test_record_put.xml";
    XmlPersonRecord person = {name: "Alice", age: "30", city: "NY"};
    check s3Client->putObject(testBucketName, objectKey, person);

    // Verify by getting as XML and checking structure
    xml response = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals((response/<name>).data(), "Alice", "XML record name mismatch");
    test:assertEquals((response/<age>).data(), "30", "XML record age mismatch");
    test:assertEquals((response/<city>).data(), "NY", "XML record city mismatch");

    // Verify round-trip: get back as record
    XmlPersonRecord recordResponse = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(recordResponse, person, "XML record round-trip mismatch");

    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithRecordContentAsXmlWithNestedPath() returns error? {
    string objectKey = "data/users/test_record.xml";
    XmlPersonRecord person = {name: "Bob", age: "25", city: "LA"};
    check s3Client->putObject(testBucketName, objectKey, person);

    // Root element should be derived from filename ("test_record")
    XmlPersonRecord recordResponse = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(recordResponse.name, "Bob", "Nested path XML record name mismatch");
    test:assertEquals(recordResponse.age, "25", "Nested path XML record age mismatch");
    test:assertEquals(recordResponse.city, "LA", "Nested path XML record city mismatch");

    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithRecordContentNonXmlExtension() returns error? {
    // Verify that non-.json/.xml keys return an error for record {} content
    string objectKey = "test_record_put.txt";
    PersonRecord person = {name: "Charlie", age: 40, city: "SF"};
    Error? result = s3Client->putObject(testBucketName, objectKey, person);
    test:assertTrue(result is Error, "Expected an error for unsupported file extension with record {} content");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithRecordArrayContent() returns error? {
    string objectKey = "test_record_array_put.csv";
    CsvPersonRecord[] people = [
        {name: "Alice", age: "30", city: "NY"},
        {name: "Bob", age: "25", city: "LA"}
    ];
    check s3Client->putObject(testBucketName, objectKey, people);
    CsvPersonRecord[] response = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(response.length(), 2, "Expected 2 records");
    test:assertEquals(response[0].name, "Alice", "Record[0] name mismatch");
    test:assertEquals(response[0].age, "30", "Record[0] age mismatch");
    test:assertEquals(response[1].name, "Bob", "Record[1] name mismatch");
    test:assertEquals(response[1].age, "25", "Record[1] age mismatch");
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectRecordAsJsonWithFileFormatOverride() returns error? {
    // Use a non-.json key but override with fileFormat = JSON
    string objectKey = "test_record_format_override.dat";
    PersonRecord person = {name: "Alice", age: 30, city: "NY"};
    check s3Client->putObject(testBucketName, objectKey, person, fileFormat = JSON);
    byte[] response = check s3Client->getObject(testBucketName, objectKey);
    json parsed = check (check string:fromBytes(response)).fromJsonString();
    test:assertEquals(check parsed.name, "Alice", "JSON fileFormat override name mismatch");
    test:assertEquals(check parsed.age, 30, "JSON fileFormat override age mismatch");
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectRecordAsXmlWithFileFormatOverride() returns error? {
    // Use a non-.xml key but override with fileFormat = XML
    string objectKey = "test_record_format_override_xml.dat";
    XmlPersonRecord person = {name: "Bob", age: "25", city: "LA"};
    check s3Client->putObject(testBucketName, objectKey, person, fileFormat = XML);
    byte[] response = check s3Client->getObject(testBucketName, objectKey);
    string responseStr = check string:fromBytes(response);
    test:assertTrue(responseStr.includes("Bob"), "XML fileFormat override should contain name");
    test:assertTrue(responseStr.includes("25"), "XML fileFormat override should contain age");
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectRecordArrayAsCsvWithFileFormatOverride() returns error? {
    // Use a non-.csv key but override with fileFormat = CSV
    string objectKey = "test_records_format_override.dat";
    CsvPersonRecord[] people = [
        {name: "Alice", age: "30", city: "NY"},
        {name: "Bob", age: "25", city: "LA"}
    ];
    check s3Client->putObject(testBucketName, objectKey, people, fileFormat = CSV);
    byte[] response = check s3Client->getObject(testBucketName, objectKey);
    string responseStr = check string:fromBytes(response);
    test:assertTrue(responseStr.includes("Alice"), "CSV fileFormat override should contain Alice");
    test:assertTrue(responseStr.includes("Bob"), "CSV fileFormat override should contain Bob");
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectRecordStreamAsCsvWithFileFormatOverride() returns error? {
    // Use a non-.csv key but override with fileFormat = CSV
    string objectKey = "test_record_stream_format_override.dat";
    CsvPersonRecord[] people = [
        {name: "Alice", age: "30", city: "NY"},
        {name: "Bob", age: "25", city: "LA"}
    ];
    stream<CsvPersonRecord, error?> recordStream = people.toStream();
    check s3Client->putObject(testBucketName, objectKey, recordStream, fileFormat = CSV);
    byte[] response = check s3Client->getObject(testBucketName, objectKey);
    string responseStr = check string:fromBytes(response);
    test:assertTrue(responseStr.includes("Alice"), "CSV stream fileFormat override should contain Alice");
    test:assertTrue(responseStr.includes("Bob"), "CSV stream fileFormat override should contain Bob");
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectRecordWithCsvFileFormatError() returns error? {
    // record {} cannot be serialized as CSV
    string objectKey = "test_record_csv_error.csv";
    PersonRecord person = {name: "Alice", age: 30, city: "NY"};
    Error? result = s3Client->putObject(testBucketName, objectKey, person, fileFormat = CSV);
    test:assertTrue(result is Error, "Expected an error for record {} with fileFormat = CSV");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectRecordArrayWithJsonFileFormatError() returns error? {
    // record {}[] requires CSV format, not JSON
    string objectKey = "test_records_json_error.csv";
    CsvPersonRecord[] people = [{name: "Alice", age: "30", city: "NY"}];
    Error? result = s3Client->putObject(testBucketName, objectKey, people, fileFormat = JSON);
    test:assertTrue(result is Error, "Expected an error for record {}[] with fileFormat = JSON");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectRecordStreamWithXmlFileFormatError() returns error? {
    // stream<record {}, error?> requires CSV format, not XML
    string objectKey = "test_record_stream_xml_error.csv";
    CsvPersonRecord[] people = [{name: "Alice", age: "30", city: "NY"}];
    stream<CsvPersonRecord, error?> recordStream = people.toStream();
    Error? result = s3Client->putObject(testBucketName, objectKey, recordStream, fileFormat = XML);
    test:assertTrue(result is Error, "Expected an error for stream<record {}, error?> with fileFormat = XML");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithByteStream() returns error? {
    string objectKey = "test_byte_stream_put.txt";
    string textContent = "Hello from byte stream upload";
    byte[][] chunks = [textContent.toBytes()];
    stream<byte[], error?> byteStream = chunks.toStream();
    check s3Client->putObject(testBucketName, objectKey, byteStream);
    string response = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(response, textContent, "Byte stream content mismatch");
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectWithRecordStream() returns error? {
    string objectKey = "test_record_stream_put.csv";
    CsvPersonRecord[] people = [
        {name: "Alice", age: "30", city: "NY"},
        {name: "Bob", age: "25", city: "LA"}
    ];
    stream<CsvPersonRecord, error?> recordStream = people.toStream();
    check s3Client->putObject(testBucketName, objectKey, recordStream);
    CsvPersonRecord[] response = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(response.length(), 2, "Expected 2 records from stream upload");
    test:assertEquals(response[0].name, "Alice", "Stream record[0] name mismatch");
    test:assertEquals(response[1].name, "Bob", "Stream record[1] name mismatch");
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectAsStream() returns error? {
    string objectKey = "test_stream_content.txt";
    string tempFilePath = "./target/temp/resources/temp_stream_file.txt";
    string streamContent = "This is content uploaded via stream";
    
    // Create a temporary file to stream from
    check io:fileWriteString(tempFilePath, streamContent);
    
    // Read content from file and upload
    byte[] fileContent = check io:fileReadBytes(tempFilePath);
    
    // Upload using putObject with byte content
    check s3Client->putObject(testBucketName, objectKey, fileContent);
    
    // Verify by downloading and checking content
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);
    record {|byte[] value;|}? chunk = check response.next();
    if chunk is record {|byte[] value;|} {
        string downloadedContent = check string:fromBytes(chunk.value);
        test:assertEquals(downloadedContent, streamContent, "Stream content mismatch");
    } else {
        test:assertFail("Failed to read uploaded stream content");
    }
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectAsStreamWithMetadata() returns error? {
    string objectKey = "test_stream_with_metadata.txt";
    string tempFilePath = "./target/temp/resources/temp_stream_meta_file.txt";
    string streamContent = "Stream content with metadata";
    
    // Create a temporary file to stream from
    check io:fileWriteString(tempFilePath, streamContent);
    
    // Read content from file
    byte[] fileContent = check io:fileReadBytes(tempFilePath);
    
    // Upload with metadata
    map<string> metadata = {
        "uploadtype": "Stream",
        "version": "1.0"
    };
    PutObjectConfig putConfig = {metadata: metadata};
    check s3Client->putObject(testBucketName, objectKey, fileContent, putConfig);
    
    // Verify metadata via getObjectMetadata
    ObjectMetadata objectMetadata = check s3Client->getObjectMetadata(testBucketName, objectKey);
    map<anydata>? userMeta = objectMetadata.userMetadata;
    if userMeta is () {
        test:assertFail("User metadata not found");
    } else {
        test:assertEquals(userMeta["uploadtype"], "Stream", "Metadata mismatch for uploadtype");
        test:assertEquals(userMeta["version"], "1.0", "Metadata mismatch for version");
    }

    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectAsStreamLargeFile() returns error? {
    string objectKey = "test_stream_large_content.txt";
    string tempFilePath = "./target/temp/resources/temp_large_stream_file.txt";
    
    // Create a larger content
    string largeContent = "";
    int i = 0;
    while i < 1000 {
        largeContent = largeContent + "Line " + i.toString() + ": This is test content for stream upload.\n";
        i = i + 1;
    }
    
    // Create a temporary file to stream from
    check io:fileWriteString(tempFilePath, largeContent);
    
    // Read content from file
    byte[] fileContent = check io:fileReadBytes(tempFilePath);
    
    // Upload using putObject with byte array
    check s3Client->putObject(testBucketName, objectKey, fileContent);
    
    // Verify by downloading and checking content length
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);
    byte[] fullContent = [];
    check from byte[] bytes in response
        do {
            fullContent.push(...bytes);
        };
    
    string downloadedContent = check string:fromBytes(fullContent);
    test:assertEquals(downloadedContent, largeContent, "Large stream content mismatch");
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectAsStreamDirect() returns error? {
    string objectKey = "testputobjectasstreamdirect.txt";
    string tempFilePath = "./target/temp/resources/tempstreamdirectfile.txt";
    string streamContent = "This is content uploaded directly via putObjectAsStream method.";
    
    // Create a temporary file to stream from
    check io:fileWriteString(tempFilePath, streamContent);
    
    // Calculate content length
    int contentLength = streamContent.toBytes().length();

    // Open file as a byte block stream
    stream<io:Block, io:Error?> fileStream = check io:fileReadBlocksAsStream(tempFilePath, 4096);
    
    // Upload using putObjectAsStream with required contentLength
    PutObjectStreamConfig config = {
        contentLength: contentLength
    };
    check s3Client->putObjectAsStream(testBucketName, objectKey, fileStream, config);
    
    // Verify by downloading and checking content
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);

    byte[] fullContent = [];
    check from byte[] bytes in response
        do {
            fullContent.push(...bytes);
        };
    
    string downloadedContent = check string:fromBytes(fullContent);
    test:assertEquals(downloadedContent, streamContent, "Stream content mismatch");
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testPutObjectAsStreamDirectWithMetadata() returns error? {
    string objectKey = "testputobjectasstreamdirectmeta.txt";
    string tempFilePath = "./target/temp/resources/tempstreamdirectmetafile.txt";
    string streamContent = "Stream content with metadata via putObjectAsStream.";
    
    // Create a temporary file to stream from
    check io:fileWriteString(tempFilePath, streamContent);
    
    // Calculate content length 
    int contentLength = streamContent.toBytes().length();

    // Open file as a byte block stream
    stream<io:Block, io:Error?> fileStream = check io:fileReadBlocksAsStream(tempFilePath, 4096);
    
    // Upload with metadata using putObjectAsStream with required contentLength
    map<string> metadata = {
        "streammethod": "direct",
        "testtype": "putObjectAsStream"
    };
    PutObjectStreamConfig putConfig = {
        contentLength: contentLength,
        metadata: metadata
    };
    check s3Client->putObjectAsStream(testBucketName, objectKey, fileStream, putConfig);
    
    // Verify metadata via presigned URL
    PresignedUrlConfig urlConfig = {
        expirationMinutes: 60,
        httpMethod: "GET"
    };
    string url = check s3Client->createPresignedUrl(testBucketName, objectKey, urlConfig);

    http:Client httpClient = check new (url);
    http:Response httpResponse = check httpClient->get("", {"Range": "bytes=0-0"});
    
    string|http:HeaderNotFoundError streamMethodResult = httpResponse.getHeader("x-amz-meta-streammethod");
    if streamMethodResult is string {
        test:assertEquals(streamMethodResult, "direct", "Metadata mismatch for streammethod");
    } else {
        test:assertFail("Metadata header 'streammethod' not found");
    }
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartAsStreamDirect() returns error? {
    string objectKey = "testuploadpartasstreamdirect.txt";
    string tempFilePath = "./target/temp/resources/tempuploadpartstream.txt";
    
    // Create content for the part (must be at least 5MB for non-last part in multipart)
    // For testing, we'll use this as the only part so size doesn't matter
    string partContent = "This is part content uploaded via uploadPartAsStream method directly.";
    check io:fileWriteString(tempFilePath, partContent);
    
    // Calculate content length 
    int contentLength = partContent.toBytes().length();

    // Create multipart upload
    string streamUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    test:assertTrue(streamUploadId.length() > 0, "Failed to create multipart upload");
    
    // Open file as a byte block stream
    stream<io:Block, io:Error?> fileStream = check io:fileReadBlocksAsStream(tempFilePath, 4096);
    
    // Upload part using uploadPartAsStream with contentLength 
    string etag = check s3Client->uploadPartAsStream(
        testBucketName,
        objectKey,
        streamUploadId,
        1,
        fileStream,
        contentLength = contentLength
    );
    test:assertTrue(etag.length() > 0, msg = "Failed to upload part via uploadPartAsStream");
    
    // Complete the multipart upload
    check s3Client->completeMultipartUpload(testBucketName, objectKey, streamUploadId, [1], [etag]);
    
    // Verify the uploaded object
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);
    record {byte[] value;}? chunk = check response.next();

    if chunk is record {byte[] value;} {
        string downloadedContent = check string:fromBytes(chunk.value);
        test:assertEquals(downloadedContent, partContent, "uploadPartAsStream content mismatch");
    } else {
        test:assertFail("Failed to read uploadPartAsStream uploaded content");
    }
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadMultiplePartsAsStreamDirect() returns error? {
    string objectKey = "testmultipartstreamdirect.txt";
    string tempFilePath1 = "./target/temp/resources/temppart1stream.txt";
    string tempFilePath2 = "./target/temp/resources/temppart2stream.txt";
    
    // AWS S3 requires each part (except the last) to be at least 5MB
    // Create 5MB content for part 1
    int minPartSize = 5 * 1024 * 1024; // 5MB
    byte[] part1Bytes = [];
    foreach int i in 0 ..< minPartSize {
        part1Bytes.push(<byte>(i % 256));
    }
    check io:fileWriteBytes(tempFilePath1, part1Bytes);
    
    // Calculate part 1 content length 
    int part1Length = part1Bytes.length();

    // Part 2 can be smaller (last part)
    string part2Content = "This is the last part uploaded via uploadPartAsStream.";
    check io:fileWriteString(tempFilePath2, part2Content);
    
    // Calculate part 2 content length 
    int part2Length = part2Content.toBytes().length();

    // Create multipart upload
    string multiPartUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    test:assertTrue(multiPartUploadId.length() > 0, "Failed to create multipart upload");
    
    // Upload part 1 using uploadPartAsStream with contentLength 
    stream<io:Block, io:Error?> fileStream1 = check io:fileReadBlocksAsStream(tempFilePath1, 65536); // 64KB chunks
    string etag1 = check s3Client->uploadPartAsStream(
        testBucketName,
        objectKey,
        multiPartUploadId,
        1,
        fileStream1,
        contentLength = part1Length
    );
    test:assertTrue(etag1.length() > 0, msg = "Failed to upload part 1 via uploadPartAsStream");
    
    // Upload part 2 using uploadPartAsStream with contentLength 
    stream<io:Block, io:Error?> fileStream2 = check io:fileReadBlocksAsStream(tempFilePath2, 4096);
    string etag2 = check s3Client->uploadPartAsStream(
        testBucketName, 
        objectKey, 
        multiPartUploadId, 
        2, 
        fileStream2, 
        contentLength = part2Length
    );
    test:assertTrue(etag2.length() > 0, msg = "Failed to upload part 2 via uploadPartAsStream");
    
    // Complete the multipart upload
    check s3Client->completeMultipartUpload(testBucketName, objectKey, multiPartUploadId, [1, 2], [etag1, etag2]);
    
    // Verify the uploaded object size
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);
    byte[] fullDownloadedContent = [];
    check from byte[] bytes in response
        do {
            fullDownloadedContent.push(...bytes);
        };
    
    int expectedSize = part1Bytes.length() + part2Content.toBytes().length();
    test:assertEquals(fullDownloadedContent.length(), expectedSize, "Multi-part stream content size mismatch");
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testGetBucketLocation() returns error? {
    string location = check s3Client->getBucketLocation(testBucketName);
    test:assertEquals(location, awsRegion, "Bucket location should match the configured region");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testAccessBucketWithDifferentRegion() returns error? {
    // Create a client configured with a different region than where the bucket exists
    aws:Region differentRegion = awsRegion == aws:US_EAST_1 ? aws:US_WEST_2 : aws:US_EAST_1;

    // Use helper function to create client with proper auth handling
    Client differentRegionClient = check createS3ClientWithRegion(differentRegion);

    // Cross-region access is enabled via the AWS SDK's crossRegionAccessEnabled feature.
    // The SDK automatically detects the bucket's actual region and routes requests there.
    // getBucketLocation should succeed and return the actual bucket region
    string location = check differentRegionClient->getBucketLocation(testBucketName);
    test:assertEquals(location, awsRegion,
        "getBucketLocation should return actual bucket region even when client uses different region");

    // listObjects should succeed transparently across regions
    ListObjectsResponse listResult = check differentRegionClient->listObjects(testBucketName);
    test:assertTrue(listResult.objects.length() >= 0,
        msg = "Cross-region listObjects should return valid objects array");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testGetBucketLocationWithInvalidBucket() returns error? {
    string|error result = s3Client->getBucketLocation("non-existent-bucket-12345-xyz");
    test:assertTrue(result is error, msg = "Expected an error for non-existent bucket");
}

@test:Config {
    dependsOn: [testCreateObject]
}
function testGetObjectMetadata() returns error? {
    ObjectMetadata metadata = check s3Client->getObjectMetadata(testBucketName, fileName);
    
    // Verify basic metadata fields
    test:assertEquals(metadata.key, fileName, "Object key mismatch");
    test:assertTrue(metadata.contentLength > 0, msg = "Content length should be greater than 0");
    test:assertTrue(metadata.eTag.length() > 0, msg = "ETag should not be empty");
    test:assertTrue(metadata.lastModified.length() > 0, msg = "Last modified should not be empty");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testGetObjectMetadataWithCustomMetadata() returns error? {
    string objectKey = "test_metadata_object.txt";
    byte[] objectContent = "Test content for metadata".toBytes();
    
    // Upload object with custom metadata
    map<string> customMetadata = {
        "author": "TestUser",
        "department": "Engineering",
        "version": "1.0"
    };
    PutObjectConfig putConfig = {
        metadata: customMetadata,
        contentType: "text/plain"
    };
    check s3Client->putObject(testBucketName, objectKey, objectContent, putConfig);
    
    // Get object metadata
    ObjectMetadata metadata = check s3Client->getObjectMetadata(testBucketName, objectKey);
    
    // Verify metadata
    test:assertEquals(metadata.key, objectKey, "Object key mismatch");
    test:assertEquals(metadata.contentLength, objectContent.length(), "Content length mismatch");
    test:assertTrue(metadata.contentType is string, msg = "Content type should be present");
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testGetObjectMetadataForNonExistentObject() returns error? {
    ObjectMetadata|error result = s3Client->getObjectMetadata(testBucketName, "non-existent-object-xyz.txt");
    test:assertTrue(result is error, msg = "Expected an error for non-existent object");
}

@test:Config {
    dependsOn: [testCreateObject]
}
function testCopyObject() returns error? {
    string sourceKey = "copy_source_object.txt";
    string destinationKey = "copy_destination_object.txt";
    byte[] sourceContent = "Content to be copied".toBytes();
    
    // Create source object
    check s3Client->putObject(testBucketName, sourceKey, sourceContent);
    
    // Copy object within the same bucket
    check s3Client->copyObject(testBucketName, sourceKey, testBucketName, destinationKey);
    
    // Verify the copied object exists and has same content
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, destinationKey);
    record {|byte[] value;|}? chunk = check response.next();
    if chunk is record {|byte[] value;|} {
        string downloadedContent = check string:fromBytes(chunk.value);
        test:assertEquals(downloadedContent, "Content to be copied", "Copied content mismatch");
    } else {
        test:assertFail("Failed to read copied object content");
    }
    check response.close();
    
    // Clean up both objects
    check s3Client->deleteObject(testBucketName, sourceKey);
    check s3Client->deleteObject(testBucketName, destinationKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testCopyObjectWithNewName() returns error? {
    string sourceKey = "original_file.txt";
    string destinationKey = "renamed_file.txt";
    byte[] content = "File content for rename test".toBytes();
    
    // Create source object
    check s3Client->putObject(testBucketName, sourceKey, content);
    
    // Copy with a different name
    check s3Client->copyObject(testBucketName, sourceKey, testBucketName, destinationKey);
    
    // Verify both objects exist
    boolean sourceExists = check s3Client->doesObjectExist(testBucketName, sourceKey);
    boolean destExists = check s3Client->doesObjectExist(testBucketName, destinationKey);
    test:assertTrue(sourceExists, msg = "Source object should still exist after copy");
    test:assertTrue(destExists, msg = "Destination object should exist after copy");
    
    // Clean up
    check s3Client->deleteObject(testBucketName, sourceKey);
    check s3Client->deleteObject(testBucketName, destinationKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testCopyObjectWithMetadata() returns error? {
    string sourceKey = "source_with_metadata.txt";
    string destinationKey = "dest_with_new_metadata.txt";
    byte[] content = "Content with metadata".toBytes();
    
    // Create source object with metadata
    map<string> sourceMetadata = {
        "originalauthor": "SourceUser"
    };
    PutObjectConfig putConfig = {metadata: sourceMetadata};
    check s3Client->putObject(testBucketName, sourceKey, content, putConfig);
    
    // Copy with new metadata (REPLACE directive)
    map<string> newMetadata = {
        "copiedby": "CopyUser",
        "copydate": "2025-12-22"
    };
    CopyObjectConfig copyConfig = {
        metadataDirective: "REPLACE",
        metadata: newMetadata
    };
    check s3Client->copyObject(testBucketName, sourceKey, testBucketName, destinationKey, copyConfig);
    
    // Verify the copied object exists
    boolean destExists = check s3Client->doesObjectExist(testBucketName, destinationKey);
    test:assertTrue(destExists, msg = "Destination object should exist after copy");
    
    // Clean up
    check s3Client->deleteObject(testBucketName, sourceKey);
    check s3Client->deleteObject(testBucketName, destinationKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testCopyObjectFromNonExistentSource() returns error? {
    error? result = s3Client->copyObject(testBucketName, "non-existent-source.txt", testBucketName, "destination.txt");
    test:assertTrue(result is error, msg = "Expected an error when copying from non-existent source");
}

@test:Config {
    dependsOn: [testCreateObject]
}
function testDoesObjectExist() returns error? {
    // Test with existing object
    boolean exists = check s3Client->doesObjectExist(testBucketName, fileName);
    test:assertTrue(exists, msg = "Object should exist");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testDoesObjectExistForNonExistentObject() returns error? {
    boolean exists = check s3Client->doesObjectExist(testBucketName, "non-existent-object-xyz-123.txt");
    test:assertFalse(exists, msg = "Non-existent object should return false");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testDoesObjectExistAfterUploadAndDelete() returns error? {
    string objectKey = "existence_test_object.txt";
    byte[] objectContent = "Test content for existence check".toBytes();
    
    // Initially object should not exist
    boolean existsBefore = check s3Client->doesObjectExist(testBucketName, objectKey);
    test:assertFalse(existsBefore, msg = "Object should not exist before upload");

    // Upload the object
    check s3Client->putObject(testBucketName, objectKey, objectContent);

    // Now object should exist
    boolean existsAfterUpload = check s3Client->doesObjectExist(testBucketName, objectKey);
    test:assertTrue(existsAfterUpload, msg = "Object should exist after upload");

    // Delete the object
    check s3Client->deleteObject(testBucketName, objectKey);

    // Object should not exist after deletion
    boolean existsAfterDelete = check s3Client->doesObjectExist(testBucketName, objectKey);
    test:assertFalse(existsAfterDelete, msg = "Object should not exist after deletion");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testDoesObjectExistWithEmptyKey() returns error? {
    boolean|error result = s3Client->doesObjectExist(testBucketName, "");
    test:assertTrue(result is error, msg = "Empty key should throw an error");
}

@test:Config {
    dependsOn: [testGetObjectAsStream]
}
function testCreatePresignedUrlGet() returns error? {
    PresignedUrlConfig urlConfig = {expirationMinutes: 60, httpMethod: "GET"};
    string url = check s3Client->createPresignedUrl(testBucketName, fileName, urlConfig);
    http:Client httpClient = check new (url);
    http:Response httpResponse = check httpClient->get("");
    test:assertEquals(httpResponse.statusCode, 200, "Failed to create presigned URL");
}

@test:Config {
    dependsOn: [testGetObjectAsStream]
}
function testCreatePresignedUrlPut() returns error? {
    PresignedUrlConfig urlConfig = {expirationMinutes: 60, httpMethod: "PUT"};
    string url = check s3Client->createPresignedUrl(testBucketName, fileName, urlConfig);
    http:Client httpClient = check new (url);
    http:Response httpResponse = check httpClient->put("", content);
    test:assertEquals(httpResponse.statusCode, 200, "Failed to create presigned URL");
}

@test:Config {
    dependsOn: [testCreateObject]
}
function testCreatePresignedUrlWithInvalidObjectName() returns error? {
    PresignedUrlConfig urlConfig = {expirationMinutes: 60, httpMethod: "GET"};
    string|error url = s3Client->createPresignedUrl(testBucketName, "", urlConfig);
    test:assertTrue(url is error, msg = "Expected an error but got a URL");
    test:assertTrue((<error>url).message().length() > 0);
}

@test:Config {
    dependsOn: [testCreateObject]
}

function testCreatePresignedUrlWithInvalidBucketName() returns error? {
    PresignedUrlConfig urlConfig = {expirationMinutes: 60, httpMethod: "GET"};
    string|error url = s3Client->createPresignedUrl("", fileName, urlConfig);
    test:assertTrue(url is error, msg = "Expected an error but got a URL");
    test:assertTrue((<error>url).message().length() > 0);
}

@test:Config {
    dependsOn: [testCreateObject]
}
function testGetObjectAsStream() returns error? {
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, fileName);
    record {|byte[] value;|}? chunk = check response.next();
    if chunk is record {|byte[] value;|} {
        string resContent = check string:fromBytes(chunk.value);
        test:assertEquals(check string:fromBytes(content), resContent, "Content mismatch");
    }
    check response.close();
}

@test:Config {
    dependsOn: [testGetObjectAsStream]
}
function testGetObject() returns error? {
    // Test getting object as byte[]
    byte[] bytesResponse = check s3Client->getObject(testBucketName, fileName);
    string resContent = check string:fromBytes(bytesResponse);
    test:assertEquals(check string:fromBytes(content), resContent, "Content mismatch in getObject as bytes");
}

@test:Config {
    dependsOn: [testCreateObject]
}
function testGetObjectAsString() returns error? {
    // Test getting object as string using getObject with string type inference
    string stringResponse = check s3Client->getObject(testBucketName, fileName);
    test:assertEquals(check string:fromBytes(content), stringResponse, "Content mismatch in getObject as string");
}

@test:Config {
    dependsOn: [testGetObjectAsString]
}
function testGetObjectAsJson() returns error? {
    // Create a JSON object first
    json jsonContent = {"name": "test", "value": 123};
    string jsonKey = "test-json-object.json";
    check s3Client->putObject(testBucketName, jsonKey, jsonContent);
    
    // Get the object as JSON using getObject with json type inference
    json response = check s3Client->getObject(testBucketName, jsonKey);
    test:assertEquals(response, jsonContent, "JSON content mismatch");
    
    // Cleanup
    check s3Client->deleteObject(testBucketName, jsonKey);
}

@test:Config {
    dependsOn: [testGetObjectAsJson]
}
function testGetObjectAsXml() returns error? {
    // Create an XML object first
    xml xmlContent = xml `<root><name>test</name><value>123</value></root>`;
    string xmlKey = "test-xml-object.xml";
    check s3Client->putObject(testBucketName, xmlKey, xmlContent);
    
    // Get the object as XML using getObject with xml type inference
    xml response = check s3Client->getObject(testBucketName, xmlKey);
    test:assertEquals(response.toString(), xmlContent.toString(), "XML content mismatch");
    
    // Cleanup
    check s3Client->deleteObject(testBucketName, xmlKey);
}

@test:Config {
    dependsOn: [testGetObjectAsXml]
}
function testGetObjectAsRecord() returns error? {
    // Create a JSON object that maps to a record
    json jsonContent = {"name": "Alice", "age": 30, "city": "NY"};
    string jsonKey = "test-record-object.json";
    check s3Client->putObject(testBucketName, jsonKey, jsonContent);

    // Get the object as a typed record using getObject with record type inference
    PersonRecord response = check s3Client->getObject(testBucketName, jsonKey);
    test:assertEquals(response.name, "Alice", "Record name mismatch");
    test:assertEquals(response.age, 30, "Record age mismatch");
    test:assertEquals(response.city, "NY", "Record city mismatch");

    // Cleanup
    check s3Client->deleteObject(testBucketName, jsonKey);
}

@test:Config {
    dependsOn: [testGetObjectAsRecord]
}
function testGetObjectAsRecordFromXml() returns error? {
    // Create an XML object
    xml xmlContent = xml `<root><name>Bob</name><age>25</age><city>LA</city></root>`;
    string xmlKey = "test-record-object.xml";
    check s3Client->putObject(testBucketName, xmlKey, xmlContent);

    // Get the object as a typed record using getObject - .xml extension triggers XML parsing
    XmlPersonRecord response = check s3Client->getObject(testBucketName, xmlKey);
    test:assertEquals(response.name, "Bob", "XML record name mismatch");
    test:assertEquals(response.age, "25", "XML record age mismatch");
    test:assertEquals(response.city, "LA", "XML record city mismatch");

    // Cleanup
    check s3Client->deleteObject(testBucketName, xmlKey);
}

@test:Config {
    dependsOn: [testGetObjectAsRecordFromXml]
}
function testGetObjectAsRecordArray() returns error? {
    // Create CSV content (first row = headers, subsequent rows = data)
    string csvContent = "name,age,city\nAlice,30,NY\nBob,25,LA";
    string csvKey = "test-record-array.csv";
    check s3Client->putObject(testBucketName, csvKey, csvContent);

    // Get the object as record[] using getObject with record array type inference
    CsvPersonRecord[] response = check s3Client->getObject(testBucketName, csvKey);
    test:assertEquals(response.length(), 2, "Expected 2 records");
    test:assertEquals(response[0].name, "Alice", "Record[0] name mismatch");
    test:assertEquals(response[0].age, "30", "Record[0] age mismatch");
    test:assertEquals(response[0].city, "NY", "Record[0] city mismatch");
    test:assertEquals(response[1].name, "Bob", "Record[1] name mismatch");
    test:assertEquals(response[1].age, "25", "Record[1] age mismatch");
    test:assertEquals(response[1].city, "LA", "Record[1] city mismatch");

    // Cleanup
    check s3Client->deleteObject(testBucketName, csvKey);
}

@test:Config {
    dependsOn: [testGetObjectAsRecordArray]
}
function testGetObjectAsRecordStream() returns error? {
    // Create CSV content (first row = headers, subsequent rows = data)
    string csvContent = "name,age,city\nAlice,30,NY\nBob,25,LA";
    string csvKey = "test-record-stream.csv";
    check s3Client->putObject(testBucketName, csvKey, csvContent);

    // Get the object as stream<record{}, error?> using getObject
    stream<CsvPersonRecord, error?> response = check s3Client->getObject(testBucketName, csvKey);

    CsvPersonRecord[] records = [];
    check from CsvPersonRecord rec in response
        do {
            records.push(rec);
        };

    test:assertEquals(records.length(), 2, "Expected 2 records from stream");
    test:assertEquals(records[0].name, "Alice", "Stream record[0] name mismatch");
    test:assertEquals(records[0].age, "30", "Stream record[0] age mismatch");
    test:assertEquals(records[1].name, "Bob", "Stream record[1] name mismatch");
    test:assertEquals(records[1].age, "25", "Stream record[1] age mismatch");

    // Cleanup
    check s3Client->deleteObject(testBucketName, csvKey);
}

@test:Config {
    dependsOn: [testGetObjectAsRecordStream]
}
function testPutRecordArrayGetRecordStream() returns error? {
    CsvPersonRecord[] people = [
        {name: "Alice", age: "30", city: "NY"},
        {name: "Bob", age: "25", city: "LA"}
    ];
    string csvKey = "test-put-arr-get-stream.csv";
    check s3Client->putObject(testBucketName, csvKey, people);

    stream<CsvPersonRecord, error?> response = check s3Client->getObject(testBucketName, csvKey);
    CsvPersonRecord[] records = [];
    check from CsvPersonRecord rec in response
        do {
            records.push(rec);
        };
    test:assertEquals(records.length(), 2, "Expected 2 records from stream");
    test:assertEquals(records[0].name, "Alice", "Round-trip stream record[0] name mismatch");
    test:assertEquals(records[1].name, "Bob", "Round-trip stream record[1] name mismatch");

    check s3Client->deleteObject(testBucketName, csvKey);
}

@test:Config {
    dependsOn: [testPutRecordArrayGetRecordStream]
}
function testGetObjectAsRecordFromNonJsonExtension() returns error? {
    // Upload JSON content as a string with a .txt extension
    string jsonContent = "{\"name\": \"Charlie\", \"age\": 40, \"city\": \"SF\"}";
    string txtKey = "test-record-nojson-ext.txt";
    check s3Client->putObject(testBucketName, txtKey, jsonContent);

    // Expecting an error since record {} target requires .json or .xml extension
    PersonRecord|Error response = s3Client->getObject(testBucketName, txtKey);
    test:assertTrue(response is Error, "Expected an error for unsupported file extension with record {} target type");

    check s3Client->deleteObject(testBucketName, txtKey);
}

@test:Config {
    dependsOn: [testGetObjectAsRecordFromNonJsonExtension]
}
function testGetObjectAsRecordWithInvalidContent() returns error? {
    string invalidKey = "test-invalid-record.json";
    string invalidContent = "this is not json at all";
    check s3Client->putObject(testBucketName, invalidKey, invalidContent);

    PersonRecord|Error response = s3Client->getObject(testBucketName, invalidKey);
    test:assertTrue(response is Error, "Expected an error for invalid record content");

    check s3Client->deleteObject(testBucketName, invalidKey);
}

@test:Config {
    dependsOn: [testGetObjectAsRecordWithInvalidContent]
}
function testPutAndGetEmptyRecordArray() returns error? {
    CsvPersonRecord[] empty = [];
    string csvKey = "test-empty-record-array.csv";
    check s3Client->putObject(testBucketName, csvKey, empty);
    byte[] rawContent = check s3Client->getObject(testBucketName, csvKey);
    test:assertEquals(rawContent.length(), 0, "Empty record array should produce empty content");
    check s3Client->deleteObject(testBucketName, csvKey);
}

@test:Config {
    dependsOn: [testPutAndGetEmptyRecordArray]
}
function testGetObjectAsJsonWithInvalidContent() returns error? {
    string invalidJsonKey = "test-invalid-json.txt";
    string invalidJsonContent = "this is not valid json {{{";
    check s3Client->putObject(testBucketName, invalidJsonKey, invalidJsonContent);

    // Expect a ProcessingError when parsing invalid JSON
    json|Error response = s3Client->getObject(testBucketName, invalidJsonKey);
    test:assertTrue(response is Error, "Expected a parsing error for invalid JSON content");

    // Cleanup
    check s3Client->deleteObject(testBucketName, invalidJsonKey);
}

@test:Config {
    dependsOn: [testGetObjectAsJsonWithInvalidContent]
}
function testGetObjectAsXmlWithInvalidContent() returns error? {
    string invalidXmlKey = "test-invalid-xml.txt";
    string invalidXmlContent = "this is not valid <xml> content <<<";
    check s3Client->putObject(testBucketName, invalidXmlKey, invalidXmlContent);

    // Expect a ProcessingError when parsing invalid XML
    xml|Error response = s3Client->getObject(testBucketName, invalidXmlKey);
    test:assertTrue(response is Error, "Expected a parsing error for invalid XML content");

    // Cleanup
    check s3Client->deleteObject(testBucketName, invalidXmlKey);
}

@test:Config {
    dependsOn: [testGetObjectAsXmlWithInvalidContent]
}
function testListObjects() returns error? {
    ListObjectsConfig listConfig = {fetchOwner: true};
    ListObjectsResponse response = check s3Client->listObjects(testBucketName, listConfig);
    test:assertTrue(response.objects.length() > 0, msg = "Failed to call listObjects()");
}

@test:Config {
    dependsOn: [testListObjects, testGetObjectMetadata, testDoesObjectExist, testCopyObject]
}
function testDeleteObject() returns error? {
    check s3Client->deleteObject(testBucketName, fileName);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testCreateMultipartUpload() returns error? {
    uploadId = check s3Client->createMultipartUpload(testBucketName, fileName2);
    test:assertTrue(uploadId.length() > 0, "Failed to create multipart upload");
}

@test:Config {
    dependsOn: [testCreateMultipartUpload]
}
function testUploadPart() returns error? {
    string etag = check s3Client->uploadPart(testBucketName, fileName2, uploadId, 1, content);
    partNumbers.push(1);
    etags.push(etag);
    test:assertTrue(etag.length() > 0, msg = "Failed to upload part");
}

@test:Config {
    dependsOn: [testUploadPart]
}
function testCompleteMultipartUpload() returns error? {
    check s3Client->completeMultipartUpload(testBucketName, fileName2, uploadId, partNumbers, etags);
}

@test:Config {
    dependsOn: [testCompleteMultipartUpload]
}
function testDeleteMultipartUpload() returns error? {
    check s3Client->deleteObject(testBucketName, fileName2);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartAsStream() returns error? {
    string objectKey = "streammultipartupload.txt";
    string tempFilePath = "./target/temp/resources/tempstreampart.txt";
    
    // Create content for the part
    string partContent = "This is part content uploaded via stream for multipart upload test.";
    check io:fileWriteString(tempFilePath, partContent);
    
    // Calculate content length 
    int contentLength = partContent.toBytes().length();

    // Create multipart upload
    string streamUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    test:assertTrue(streamUploadId.length() > 0, "Failed to create multipart upload for stream test");
    
    // Open file as a byte block stream
    stream<byte[], error?> byteStream = check io:fileReadBlocksAsStream(tempFilePath, 4096);
    
    // Upload part using uploadPartAsStream API with contentLength 
    string etag = check s3Client->uploadPartAsStream(
        testBucketName,
        objectKey,
        streamUploadId,
        1,
        byteStream,
        contentLength = contentLength
    );
    test:assertTrue(etag.length() > 0, msg = "Failed to upload part via stream");
    
    // Complete the multipart upload
    check s3Client->completeMultipartUpload(testBucketName, objectKey, streamUploadId, [1], [etag]);
    
    // Verify the uploaded object
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);
    record {byte[] value;}? chunk = check response.next();

    if chunk is record {byte[] value;} {
        string downloadedContent = check string:fromBytes(chunk.value);
        test:assertEquals(downloadedContent, partContent, "Stream uploaded content mismatch");
    } else {
        test:assertFail("Failed to read stream uploaded content");
    }
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadMultiplePartsAsStream() returns error? {
    string objectKey = "multipartstreamupload.txt";
    string tempFilePath1 = "./target/temp/resources/tempmultipart1.bin";
    string tempFilePath2 = "./target/temp/resources/tempmultipart2.txt";
    
    // AWS S3 requires each part (except the last) to be at least 5MB
    int minPartSize = 5 * 1024 * 1024; // 5MB minimum
    byte[] part1Content = [];
    foreach int i in 0 ..< minPartSize {
        part1Content.push(<byte>(i % 256));
    }

    string part2Content = "This is the second part of the multipart upload.";
    
    // Calculate content lengths before writing files 
    int part1Length = part1Content.length();
    int part2Length = part2Content.toBytes().length();

    // Write part contents to temp files
    check io:fileWriteBytes(tempFilePath1, part1Content);
    check io:fileWriteString(tempFilePath2, part2Content);
    
    // Create multipart upload
    string multiPartUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    test:assertTrue(multiPartUploadId.length() > 0, "Failed to create multipart upload");
    
    // Upload parts using uploadPartAsStream API with contentLength 
    stream<byte[], error?> part1Stream = check io:fileReadBlocksAsStream(tempFilePath1, 65536);
    string etag1 = check s3Client->uploadPartAsStream(
        testBucketName,
        objectKey,
        multiPartUploadId,
        1,
        part1Stream,
        contentLength = part1Length
    );
    
    stream<byte[], error?> part2Stream = check io:fileReadBlocksAsStream(tempFilePath2, 4096);
    string etag2 = check s3Client->uploadPartAsStream(
        testBucketName,
        objectKey,
        multiPartUploadId,
        2,
        part2Stream,
        contentLength = part2Length
    );
    
    test:assertTrue(etag1.length() > 0, msg = "Failed to upload part 1");
    test:assertTrue(etag2.length() > 0, msg = "Failed to upload part 2");
    
    // Complete the multipart upload
    check s3Client->completeMultipartUpload(testBucketName, objectKey, multiPartUploadId, [1, 2], [etag1, etag2]);
    
    // Verify the uploaded object has the correct size (part1 + part2)
    stream<byte[], error?> response = check s3Client->getObject(testBucketName, objectKey);
    byte[] fullDownloadedContent = [];
    check from byte[] bytes in response
        do {
            fullDownloadedContent.push(...bytes);
        };
    
    int expectedSize = part1Content.length() + part2Content.toBytes().length();
    test:assertEquals(fullDownloadedContent.length(), expectedSize, "Multi-part content size mismatch");
    check response.close();
    
    // Clean up
    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testAbortMultipartUploadForStreamTest() returns error? {
    string objectKey = "abort_stream_multipart.txt";
    
    // Create multipart upload
    string abortUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    test:assertTrue(abortUploadId.length() > 0, "Failed to create multipart upload for abort test");
    
    // Upload a part
    byte[] partContent = "Part to be aborted".toBytes();
    string etag = check s3Client->uploadPart(testBucketName, objectKey, abortUploadId, 1, partContent);
    test:assertTrue(etag.length() > 0, msg = "Failed to upload part for abort test");
    
    // Abort the multipart upload
    check s3Client->abortMultipartUpload(testBucketName, objectKey, abortUploadId);
    
    // Verify the object doesn't exist (upload was aborted, not completed)
    boolean exists = check s3Client->doesObjectExist(testBucketName, objectKey);
    test:assertFalse(exists, msg = "Object should not exist after aborting multipart upload");
}

@test:Config {
    dependsOn: [testDeleteMultipartUpload, testDeleteObject]
}
function testDeleteBucketApi() returns error? {
    int randomSuffix = check random:createIntInRange(100000, 999999);
    string tempBucketName = testBucketName + "-temp-delete-test-" + randomSuffix.toString();
    
    // Create a temporary bucket for deletion test
    CreateBucketConfig bucketConfig = {acl: PRIVATE};
    error? createResult = s3Client->createBucket(tempBucketName, bucketConfig);
    if createResult is error && createResult !is BucketAlreadyOwnedByYouError {
        return createResult;
    }
    
    // Delete the temporary bucket
    check s3Client->deleteBucket(tempBucketName);
    
    // Verify bucket is deleted by trying to get its location (should fail)
    string|error locationResult = s3Client->getBucketLocation(tempBucketName);
    test:assertTrue(locationResult is error, msg = "Bucket should not exist after deletion");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testDeleteBucketWithInvalidName() returns error? {
    error? result = s3Client->deleteBucket("non-existent-bucket-12345-xyz");
    test:assertTrue(result is error, msg = "Expected an error for non-existent bucket");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testAbortFileUpload() returns error? {
    // Create a multipart upload and abort it within this test to avoid relying on
    // the module-level `uploadId` which may not be set at execution time.
    string localUploadId = check s3Client->createMultipartUpload(testBucketName, fileName2);
    test:assertTrue(localUploadId.length() > 0, "Failed to create multipart upload for file abort test");

    // Upload a small part so there is something to abort
    byte[] partContent = "Part to be aborted".toBytes();
    string etag = check s3Client->uploadPart(testBucketName, fileName2, localUploadId, 1, partContent);
    test:assertTrue(etag.length() > 0, msg = "Failed to upload part for abort test");

    // Abort the multipart upload
    check s3Client->abortMultipartUpload(testBucketName, fileName2, localUploadId);

    // Verify the object doesn't exist after abort
    boolean exists = check s3Client->doesObjectExist(testBucketName, fileName2);
    test:assertFalse(exists, msg = "Object should not exist after aborting multipart upload");
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithRecordAsJson() returns error? {
    string objectKey = "multipart_record.json";
    PersonRecord person = {name: "Alice", age: 30, city: "NY"};

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string etag = check s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, person);
    test:assertTrue(etag.length() > 0, msg = "Failed to upload record part as JSON");

    check s3Client->completeMultipartUpload(testBucketName, objectKey, mpUploadId, [1], [etag]);

    PersonRecord response = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(response, person, "Multipart record JSON content mismatch");

    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithRecordAsXml() returns error? {
    string objectKey = "multipart_record.xml";
    XmlPersonRecord person = {name: "Bob", age: "25", city: "LA"};

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string etag = check s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, person);
    test:assertTrue(etag.length() > 0, msg = "Failed to upload record part as XML");

    check s3Client->completeMultipartUpload(testBucketName, objectKey, mpUploadId, [1], [etag]);

    XmlPersonRecord response = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(response, person, "Multipart record XML content mismatch");

    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithRecordArray() returns error? {
    string objectKey = "multipart_records.csv";
    CsvPersonRecord[] people = [
        {name: "Alice", age: "30", city: "NY"},
        {name: "Bob", age: "25", city: "LA"}
    ];

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string etag = check s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, people);
    test:assertTrue(etag.length() > 0, msg = "Failed to upload record array part as CSV");

    check s3Client->completeMultipartUpload(testBucketName, objectKey, mpUploadId, [1], [etag]);

    CsvPersonRecord[] response = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(response.length(), 2, "Expected 2 records from multipart CSV upload");
    test:assertEquals(response[0].name, "Alice", "Multipart CSV record[0] name mismatch");
    test:assertEquals(response[1].name, "Bob", "Multipart CSV record[1] name mismatch");

    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithByteStream() returns error? {
    string objectKey = "multipart_bytestream.txt";
    string textContent = "Hello from byte stream upload part";
    byte[][] chunks = [textContent.toBytes()];
    stream<byte[], error?> byteStream = chunks.toStream();

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string etag = check s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, byteStream);
    test:assertTrue(etag.length() > 0, msg = "Failed to upload byte stream part");

    check s3Client->completeMultipartUpload(testBucketName, objectKey, mpUploadId, [1], [etag]);

    string response = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(response, textContent, "Multipart byte stream content mismatch");

    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithRecordStream() returns error? {
    string objectKey = "multipart_recordstream.csv";
    CsvPersonRecord[] people = [
        {name: "Alice", age: "30", city: "NY"},
        {name: "Bob", age: "25", city: "LA"}
    ];
    stream<CsvPersonRecord, error?> recordStream = people.toStream();

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string etag = check s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, recordStream);
    test:assertTrue(etag.length() > 0, msg = "Failed to upload record stream part as CSV");

    check s3Client->completeMultipartUpload(testBucketName, objectKey, mpUploadId, [1], [etag]);

    CsvPersonRecord[] response = check s3Client->getObject(testBucketName, objectKey);
    test:assertEquals(response.length(), 2, "Expected 2 records from multipart record stream upload");
    test:assertEquals(response[0].name, "Alice", "Multipart record stream[0] name mismatch");
    test:assertEquals(response[1].name, "Bob", "Multipart record stream[1] name mismatch");

    check s3Client->deleteObject(testBucketName, objectKey);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithRecordInvalidExtension() returns error? {
    string objectKey = "multipart_record.txt";
    PersonRecord person = {name: "Alice", age: 30, city: "NY"};

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string|Error result = s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, person);
    test:assertTrue(result is Error, "Expected an error for record {} with .txt extension in uploadPart");

    check s3Client->abortMultipartUpload(testBucketName, objectKey, mpUploadId);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithRecordArrayInvalidExtension() returns error? {
    string objectKey = "multipart_records.json";
    CsvPersonRecord[] people = [
        {name: "Alice", age: "30", city: "NY"}
    ];

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string|Error result = s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, people);
    test:assertTrue(result is Error, "Expected an error for record {}[] with .json extension in uploadPart");

    check s3Client->abortMultipartUpload(testBucketName, objectKey, mpUploadId);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithRecordStreamInvalidExtension() returns error? {
    string objectKey = "multipart_recordstream.json";
    CsvPersonRecord[] people = [
        {name: "Alice", age: "30", city: "NY"}
    ];
    stream<CsvPersonRecord, error?> recordStream = people.toStream();

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string|Error result = s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, recordStream);
    test:assertTrue(result is Error, "Expected an error for stream<record {}, error?> with .json extension in uploadPart");

    check s3Client->abortMultipartUpload(testBucketName, objectKey, mpUploadId);
}

// ---- fileFormat override tests for uploadPart ----

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithRecordJsonFileFormatOverride() returns error? {
    // Use a non-.json key but override with fileFormat = JSON
    string objectKey = "multipart_record_format.dat";
    PersonRecord person = {name: "Alice", age: 30, city: "NY"};

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string|Error result = s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, person, fileFormat = JSON);
    test:assertTrue(result is string, "uploadPart with fileFormat = JSON should succeed");

    check s3Client->abortMultipartUpload(testBucketName, objectKey, mpUploadId);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithRecordArrayCsvFileFormatOverride() returns error? {
    // Use a non-.csv key but override with fileFormat = CSV
    string objectKey = "multipart_records_format.dat";
    CsvPersonRecord[] people = [{name: "Alice", age: "30", city: "NY"}];

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string|Error result = s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, people, fileFormat = CSV);
    test:assertTrue(result is string, "uploadPart with fileFormat = CSV for record []should succeed");

    check s3Client->abortMultipartUpload(testBucketName, objectKey, mpUploadId);
}

@test:Config {
    dependsOn: [testCreateBucket]
}
function testUploadPartWithRecordCsvFileFormatError() returns error? {
    // record {} cannot be serialized as CSV
    string objectKey = "multipart_record_csv_err.csv";
    PersonRecord person = {name: "Alice", age: 30, city: "NY"};

    string mpUploadId = check s3Client->createMultipartUpload(testBucketName, objectKey);
    string|Error result = s3Client->uploadPart(testBucketName, objectKey, mpUploadId, 1, person, fileFormat = CSV);
    test:assertTrue(result is Error, "Expected an error for record {} with fileFormat = CSV in uploadPart");

    check s3Client->abortMultipartUpload(testBucketName, objectKey, mpUploadId);
}

@test:AfterSuite {}
function testDeleteBucket() returns error? {
    // Nothing to clean when no bucket creation was attempted (e.g. only the local client-settings group ran)
    if !testBucketCreationAttempted {
        return;
    }
    // Clean up any remaining objects before deleting bucket
    ListObjectsResponse|error listResult = s3Client->listObjects(testBucketName);
    if listResult is ListObjectsResponse {
        foreach S3Object obj in listResult.objects {
            Error? deleteResult = s3Client->deleteObject(testBucketName, obj.key);
            if deleteResult is error {
                // Ignore delete errors during cleanup
            }
        }
    }
    // Now delete the bucket - ignore all errors (cleanup only)
    error? deleteError = s3Client->deleteBucket(testBucketName);
    if deleteError is () {
        return;
    }
}
