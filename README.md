# Ballerina Amazon S3 Connector

[![Build Status](https://travis-ci.org/ballerina-platform/module-ballerinax-aws.s3.svg?branch=master)](https://travis-ci.org/ballerina-platform/module-ballerinax-aws.s3)
[![codecov](https://codecov.io/gh/ballerina-platform/module-ballerinax-aws.s3/branch/master/graph/badge.svg)](https://codecov.io/gh/ballerina-platform/module-ballerinax-aws.s3)
[![GitHub Last Commit](https://img.shields.io/github/last-commit/ballerina-platform/module-ballerinax-aws.s3.svg)](https://github.com/ballerina-platform/module-ballerinax-aws.s3./commits/master)
[![GraalVM Check](https://github.com/ballerina-platform/module-ballerinax-aws.s3/actions/workflows/build-with-bal-test-native.yml/badge.svg)](https://github.com/ballerina-platform/module-ballerinax-aws.s3/actions/workflows/build-with-bal-test-native.yml)
[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](https://opensource.org/licenses/Apache-2.0)

## Overview

Store, retrieve, and manage objects and buckets in Amazon S3 (Simple Storage Service), the scalable cloud object storage service from AWS.

[Amazon S3](https://aws.amazon.com/s3/) (Simple Storage Service) is a highly scalable, durable, and secure object storage service provided by Amazon Web Services (AWS). It is designed to store and retrieve any amount of data from anywhere on the web, making it ideal for a wide range of use cases, including data backup, archiving, content distribution, and big data analytics.

The `ballerinax/aws.s3` connector offers APIs to connect and interact with [Amazon S3](https://docs.aws.amazon.com/AmazonS3/latest/API/Type_API_Reference.html), built on the AWS SDK v2. It supports creating, listing, and deleting buckets, uploading, retrieving, and deleting objects, managing object metadata and tagging, multipart uploads, and bucket and object access control lists (ACLs).

### Key Features

- Bucket management (create, list, delete)
- Object upload, retrieval, and deletion
- Object metadata and tagging support
- Multipart upload for large objects
- Bucket and object access control lists (ACLs)
- Secure communication with AWS IAM authentication
- GraalVM compatible for native image builds

## Setup guide

To use the Ballerina AWS S3 connector, you need an AWS account with the necessary IAM user credentials. For detailed steps on obtaining these credentials, refer to the [Obtaining IAM user credentials](https://central.ballerina.io/ballerinax/aws/latest#obtaining-iam-user-credentials) guide.

## Quickstart

To use the `aws.s3` connector in your Ballerina application, update your `.bal` file as follows.

### Step 1: Import the module

Import the `aws.s3` module and the `aws` module.

```ballerina
import ballerinax/aws;
import ballerinax/aws.s3;
```

### Step 2: Instantiate a new connector

Instantiate an `s3:Client` with the obtained credentials.

```ballerina
configurable string accessKeyId = ?;
configurable string secretAccessKey = ?;

final s3:Client s3Client = check new ({
   region: aws:US_EAST_1,
   auth: {
      accessKeyId,
      secretAccessKey
   }
});
```

#### Alternative authentication methods

##### Profile-based authentication

You can use AWS profile-based authentication as an alternative to static credentials.

```ballerina
final s3:Client s3Client = check new ({
   region: aws:US_EAST_1,
   auth: {
      profileName: "myAwsProfile",
      credentialsFilePath: "/path/to/custom/credentials"
   }
});
```

> **Note:** Ensure your AWS credentials file follows the standard format.
>
> ```ini
> [default]
> aws_access_key_id = YOUR_ACCESS_KEY_ID
> aws_secret_access_key = YOUR_SECRET_ACCESS_KEY
>
> [myAwsProfile]
> aws_access_key_id = ANOTHER_ACCESS_KEY_ID
> aws_secret_access_key = ANOTHER_SECRET_ACCESS_KEY
> ```

##### Default credential provider chain

The standard default credential provider chain, trying each of the following in order and taking the first source that yields credentials:

1. Environment variables (`AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`, and `AWS_WEB_IDENTITY_TOKEN_FILE` if set)
2. The shared config/credentials file's active profile (`AWS_PROFILE`, or `default` if unset) — which may itself resolve via SSO, an external process, or a chained `AssumeRole` call, depending on that profile's configuration
3. Container credentials (ECS/EKS)
4. EC2 instance profile (IMDS)

```ballerina
import ballerinax/aws.auth;

final s3:Client s3Client = check new ({
   region: aws:US_EAST_1,
   auth: auth:DEFAULT_CREDENTIALS
});
```

#### Client settings

The optional `proxy`, `secureSocket`, `timeout`, `retryConfig` and `poolConfig` fields of `ConnectionConfig` (from `aws:ClientConfig`) apply to the S3 client and, unless `credentialProviderConfig` is set, to the STS and IAM Identity Center calls of assume-role, web identity and SSO credentials. For example, behind a proxy with a custom CA certificate:

```ballerina
final s3:Client s3Client = check new ({
    region: aws:US_EAST_1,
    auth: {
        accessKeyId: "<ACCESS_KEY_ID>",
        secretAccessKey: "<SECRET_ACCESS_KEY>"
    },
    proxy: {host: "proxy.internal", port: 3128},
    secureSocket: {cert: "/etc/ssl/custom-ca.pem"},
    timeout: 60,
    retryConfig: {count: 3, interval: 0.5, maxWaitInterval: 10},
    poolConfig: {maxActiveConnections: 50}
});
```

To give the credential calls other settings than S3, set `credentialProviderConfig`. It is used as given, with no field-by-field merge: a field left out gets the AWS SDK default. For example, S3 through a proxy and STS with a 10-second timeout and no `proxy` (STS is then reached directly, or through `HTTP_PROXY`/`HTTPS_PROXY` when those environment variables are set):

```ballerina
final s3:Client s3Client = check new ({
    region: aws:US_EAST_1,
    auth: {
        roleArn: "<ROLE_ARN>",
        sourceCredentials: auth:DEFAULT_CREDENTIALS
    },
    proxy: {host: "proxy.internal", port: 3128},
    credentialProviderConfig: {timeout: 10}
});
```

Setting `secureSocket.enable` to `false` turns off all certificate checks, and setting `secureSocket.verifyHostName` to `false` skips only the host name check. Either logs a warning; use them only for local development and testing. See the [specification](https://github.com/ballerina-platform/module-ballerinax-aws.s3/blob/master/docs/spec/spec.md) for all fields.

### Step 3: Invoke the connector operations

Now, utilize the available connector operations. A sample use case is shown below.

```ballerina
public function main() returns error? {
   check s3Client->createBucket("add-unique-bucket-name");
}
```

### Step 4: Run the Ballerina application

Use the following command to compile and run the Ballerina program.

```bash
bal run
```

## Examples

The `ballerinax/aws.s3` connector provides practical examples illustrating usage in various scenarios. Explore these [examples](https://github.com/ballerina-platform/module-ballerinax-aws.s3/tree/master/examples), covering the following use cases.

1. [S3 Report Archiver](https://github.com/ballerina-platform/module-ballerinax-aws.s3/tree/master/examples/s3-report-archiver): Implements an ETL-style workflow that processes CSV reports and archives them to Amazon S3. Reads report data, transforms it, and uploads the results to a designated S3 bucket for long-term storage.

2. [FTP to S3 Sync](https://github.com/ballerina-platform/module-ballerinax-aws.s3/tree/master/examples/ftp-to-s3-sync): Syncs files from an FTP server to Amazon S3. Downloads files from the FTP source, uploads them to an S3 bucket, and generates a summary report of skipped or failed transfers.

## Build from the source

### Prerequisites

1. Download and install Java SE Development Kit (JDK) version 25. You can download it from either of the following sources:
   - [Oracle JDK](https://www.oracle.com/java/technologies/downloads/)
   - [OpenJDK](https://adoptium.net/)

   > **Note:** Set the `JAVA_HOME` environment variable to the path of the JDK installation.

2. Download and install [Ballerina Swan Lake](https://ballerina.io/).

3. Download and install [Docker](https://www.docker.com/get-started).

### Build options

Execute the commands below to build from the source.

1. To build the package:

   ```bash
   ./gradlew clean build
   ```

2. To run the tests:

   ```bash
   ./gradlew clean test
   ```

3. To build without the tests:

   ```bash
   ./gradlew clean build -x test
   ```

4. To run tests against different environments:

   ```bash
   ./gradlew clean test -Pgroups=<Comma separated groups/test cases>
   ```

5. To debug the package with a remote debugger:

   ```bash
   ./gradlew clean build -Pdebug=<port>
   ```

6. To debug with the Ballerina language:

   ```bash
   ./gradlew clean build -PbalJavaDebug=<port>
   ```

7. Publish the generated artifacts to the local Ballerina Central repository:

   ```bash
   ./gradlew clean build -PpublishToLocalCentral=true
   ```

8. Publish the generated artifacts to the Ballerina Central repository:

   ```bash
   ./gradlew clean build -PpublishToCentral=true
   ```

## Contributing to Ballerina

As an open source project, Ballerina welcomes contributions from the community.

For more information, go to the [contribution guidelines](https://github.com/ballerina-platform/ballerina-lang/blob/master/CONTRIBUTING.md).

## Code of conduct

All contributors are encouraged to read the [Ballerina Code of Conduct](https://ballerina.io/code-of-conduct).

## Useful links

- Discuss code changes of the Ballerina project in [ballerina-dev@googlegroups.com](mailto:ballerina-dev@googlegroups.com).
- Chat live with us via our [Discord server](https://discord.gg/ballerinalang).
- Post all technical questions on Stack Overflow with the [#ballerina](https://stackoverflow.com/questions/tagged/ballerina) tag.
