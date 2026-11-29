# 🛠️ AWS S3 Publish Logs

Uploads logs from archive folder into AWS S3 bucket. Logs are gzipped before
upload.

Set `batch_upload: "true"` in the step's `with` inputs to enable recursive
uploads. The action stages files in a temporary directory and runs one
`aws s3 cp --recursive` per content type and encoding. Staging needs enough
local disk space for the files prepared for upload.

## Usage Example

An example workflow step using this action:

<!-- markdownlint-disable MD013 -->
```yaml
- name: AWS S3 Publish Logs
  uses: fdio/.github/.github/actions/aws-s3-publish-logs@master
```
<!-- markdownlint-enable MD013 -->

## Inputs

<!-- markdownlint-disable MD013 -->

| Variable Name         | Description                                                   |
| --------------------- | ------------------------------------------------------------- |
| aws_access_key_id     | Unique, public identifier for an AWS IAM user.                |
| aws_secret_access_key | Long-term security credential for AWS account or an IAM user. |
| aws_region            | AWS region for S3 bucket.                                     |
| s3_bucket             | Name of the Amazon S3 bucket.                                 |
| s3_path               | Upload path within the bucket's publishing prefix.            |
| s3_url                | Public base URL for the published link.                       |
| archives_path         | Source directory with logs artifact to archive.               |
| batch_upload          | Use recursive uploads grouped by content type and encoding. Defaults to `"false"`. |

<!-- markdownlint-enable MD013 -->

## Requirements/Dependencies

The gzip command-line tool must be available in the environment for the action
to succeed.
