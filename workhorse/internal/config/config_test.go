package config

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"
)

const azureConfig = `
[object_storage]
provider = "AzureRM"

[object_storage.azurerm]
azure_storage_account_name = "azuretester"
azure_storage_access_key = "deadbeef"
`

const azureConfigWithManagedIdentity = `
[object_storage]
provider = "AzureRM"

[object_storage.azurerm]
azure_storage_account_name = "azuretester"
`

const googleConfigWithKeyLocation = `
[object_storage]
provider = "Google"

[object_storage.google]
google_json_key_location = "../../testdata/google_dummy_credentials.json"
`

const googleConfigWithKeyString = `
[object_storage]
provider = "Google"

[object_storage.google]
google_json_key_string = """
{
  "type": "service_account"
}
"""
`

const googleConfigWithApplicationDefault = `
[object_storage]
provider = "Google"

[object_storage.google]
google_application_default = true
`

func TestLoadEmptyConfig(t *testing.T) {
	config := ``

	cfg, err := LoadConfig(config)
	require.NoError(t, err)

	require.Empty(t, cfg.AltDocumentRoot)
	require.Equal(t, uint64(250000), cfg.ImageResizerConfig.MaxFilesize)
	require.GreaterOrEqual(t, cfg.ImageResizerConfig.MaxScalerProcs, uint32(2))

	require.Equal(t, ObjectStorageCredentials{}, cfg.ObjectStorageCredentials)
	require.NoError(t, cfg.RegisterGoCloudURLOpeners())
}

func TestLoadObjectStorageConfig(t *testing.T) {
	config := `
[object_storage]
provider = "AWS"

[object_storage.s3]
aws_access_key_id = "minio"
aws_secret_access_key = "gdk-minio"
`

	cfg, err := LoadConfig(config)
	require.NoError(t, err)

	require.NotNil(t, cfg.ObjectStorageCredentials, "Expected object storage credentials")

	expected := ObjectStorageCredentials{
		Provider: "AWS",
		S3Credentials: S3Credentials{
			AwsAccessKeyID:     "minio",
			AwsSecretAccessKey: "gdk-minio",
		},
	}

	require.Equal(t, expected, cfg.ObjectStorageCredentials)
}

func TestRegisterGoCloudAzureURLOpeners(t *testing.T) {
	cfg, err := LoadConfig(azureConfig)
	require.NoError(t, err)

	expected := ObjectStorageCredentials{
		Provider: "AzureRM",
		AzureCredentials: AzureCredentials{
			AccountName: "azuretester",
			AccountKey:  "deadbeef",
		},
	}

	require.Equal(t, expected, cfg.ObjectStorageCredentials)
	testRegisterGoCloudURLOpener(t, cfg, "azblob")
}

func TestRegisterGoCloudAzureURLOpenersWithManagedIdentity(t *testing.T) {
	cfg, err := LoadConfig(azureConfigWithManagedIdentity)
	require.NoError(t, err)

	expected := ObjectStorageCredentials{
		Provider: "AzureRM",
		AzureCredentials: AzureCredentials{
			AccountName: "azuretester",
		},
	}

	require.Equal(t, expected, cfg.ObjectStorageCredentials)
	testRegisterGoCloudURLOpener(t, cfg, "azblob")
}

func TestRegisterGoCloudGoogleURLOpenersWithJSONKeyLocation(t *testing.T) {
	cfg, err := LoadConfig(googleConfigWithKeyLocation)
	require.NoError(t, err)

	expected := ObjectStorageCredentials{
		Provider: "Google",
		GoogleCredentials: GoogleCredentials{
			JSONKeyLocation: "../../testdata/google_dummy_credentials.json",
		},
	}

	require.Equal(t, expected, cfg.ObjectStorageCredentials)
	testRegisterGoCloudURLOpener(t, cfg, "gs")
}

func TestRegisterGoCloudGoogleURLOpenersWithJSONKeyString(t *testing.T) {
	cfg, err := LoadConfig(googleConfigWithKeyString)
	require.NoError(t, err)

	expected := ObjectStorageCredentials{
		Provider: "Google",
		GoogleCredentials: GoogleCredentials{
			JSONKeyString: `{
  "type": "service_account"
}
`,
		},
	}

	require.Equal(t, expected, cfg.ObjectStorageCredentials)
	testRegisterGoCloudURLOpener(t, cfg, "gs")
}

func TestRegisterGoCloudGoogleURLOpenersWithApplicationDefault(t *testing.T) {
	cfg, err := LoadConfig(googleConfigWithApplicationDefault)
	require.NoError(t, err)

	expected := ObjectStorageCredentials{
		Provider: "Google",
		GoogleCredentials: GoogleCredentials{
			ApplicationDefault: true,
		},
	}

	require.Equal(t, expected, cfg.ObjectStorageCredentials)

	path, err := filepath.Abs("../../testdata/google_dummy_credentials.json")
	require.NoError(t, err)

	t.Setenv("GOOGLE_APPLICATION_CREDENTIALS", path)

	testRegisterGoCloudURLOpener(t, cfg, "gs")
}

func testRegisterGoCloudURLOpener(t *testing.T, cfg *Config, bucketScheme string) {
	t.Helper()
	require.NoError(t, cfg.RegisterGoCloudURLOpeners())
	require.Equal(t, []string{bucketScheme}, cfg.ObjectStorageConfig.URLMux.BucketSchemes())
}

func TestLoadImageResizerConfig(t *testing.T) {
	config := `
[image_resizer]
max_scaler_procs = 200
max_filesize = 350000
`

	cfg, err := LoadConfig(config)
	require.NoError(t, err)

	require.NotNil(t, cfg.ImageResizerConfig, "Expected image resizer config")

	expected := ImageResizerConfig{
		MaxScalerProcs: 200,
		MaxFilesize:    350000,
	}

	require.Equal(t, expected, cfg.ImageResizerConfig)
}

func TestAltDocumentConfig(t *testing.T) {
	config := `
alt_document_root = "/path/to/documents"
`

	cfg, err := LoadConfig(config)
	require.NoError(t, err)

	require.Equal(t, "/path/to/documents", cfg.AltDocumentRoot)
}

func TestDefaultConfig(t *testing.T) {
	cfg := NewDefaultConfig()

	require.Equal(t, uint64(250000), cfg.ImageResizerConfig.MaxFilesize)
}

func TestLoadConfigFromFile(t *testing.T) {
	config := `
[image_resizer]
max_filesize = 350000
`

	fileName := createTempFile(t, []byte(config))

	cfg, err := LoadConfigFromFile(&fileName)
	require.NoError(t, err)

	require.Equal(t, uint64(350000), cfg.ImageResizerConfig.MaxFilesize)
}

func createTempFile(t *testing.T, contents []byte) string {
	t.Helper()

	tmpFile, err := os.CreateTemp(t.TempDir(), "config.toml")
	require.NoError(t, err)
	defer tmpFile.Close()

	_, err = tmpFile.Write(contents)
	require.NoError(t, err)

	return tmpFile.Name()
}

func TestCircuitBreakerConfig(t *testing.T) {
	config := `
[circuit_breaker]
enabled = true
timeout = 90
interval = 360
max_requests = 2
consecutive_failures = 10
`

	cfg, err := LoadConfig(config)
	require.NoError(t, err)

	require.NotNil(t, cfg.CircuitBreakerConfig, "Expected circuit breaker config")

	expected := CircuitBreakerConfig{
		Enabled:             true,
		Timeout:             90,
		Interval:            360,
		MaxRequests:         2,
		ConsecutiveFailures: 10,
	}

	require.Equal(t, expected, cfg.CircuitBreakerConfig)
}

func TestGitwayConfig(t *testing.T) {
	const wantInvalidURLErr = "gitway url"

	tests := []struct {
		desc    string
		file    string
		wantURL string
		wantErr string
	}{
		{desc: "unset", file: ``},
		{desc: "an http URL", file: "[gitway]\nurl = \"http://gitway.internal:8181\"", wantURL: "http://gitway.internal:8181"},
		{desc: "an https URL", file: "[gitway]\nurl = \"https://gitway.internal\"", wantURL: "https://gitway.internal"},
		{desc: "no scheme", file: "[gitway]\nurl = \"gitway.internal:8181\"", wantErr: wantInvalidURLErr},
		{desc: "unix socket", file: "[gitway]\nurl = \"unix:/run/gitway.sock\"", wantErr: wantInvalidURLErr},
		{desc: "empty", file: "[gitway]\nurl = \"\"", wantErr: wantInvalidURLErr},
		{desc: "a path", file: "[gitway]\nurl = \"http://lb.internal/gitway\"", wantErr: wantInvalidURLErr},
		{desc: "a query", file: "[gitway]\nurl = \"http://gitway.internal/?x=1\"", wantErr: wantInvalidURLErr},
		// The error names the URL with its password masked, since it lands in the startup log.
		{desc: "credentials", file: "[gitway]\nurl = \"http://u:secret@gitway.internal\"", wantErr: `gitway url "http://u:xxxxx@gitway.internal"`},
		{desc: "a fragment", file: "[gitway]\nurl = \"http://gitway.internal#x\"", wantErr: wantInvalidURLErr},
		{desc: "an empty query", file: "[gitway]\nurl = \"http://gitway.internal?\"", wantErr: wantInvalidURLErr},
		{desc: "an empty port", file: "[gitway]\nurl = \"http://gitway.internal:\"", wantErr: wantInvalidURLErr},
		{desc: "an IPv6 address", file: "[gitway]\nurl = \"http://[fd00::5]:8181\"", wantURL: "http://[fd00::5]:8181"},
		{desc: "a trailing slash", file: "[gitway]\nurl = \"http://gitway.internal:8181/\"", wantURL: "http://gitway.internal:8181/"},
	}

	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			file, err := LoadConfig(tc.file)
			require.NoError(t, err)

			cfg := NewDefaultConfig()
			err = cfg.MergeFromFile(file, "")

			if tc.wantErr != "" {
				require.ErrorContains(t, err, tc.wantErr)
				return
			}

			require.NoError(t, err)

			if tc.wantURL == "" {
				require.Nil(t, cfg.GitwayURL())
				return
			}

			require.Equal(t, tc.wantURL, cfg.GitwayURL().String())
		})
	}
}

func TestLoadConfigRefusesAnUnparsableURL(t *testing.T) {
	_, err := LoadConfig("[redis]\nURL = \"redis://[::1\"")
	require.ErrorContains(t, err, "missing ']' in host")
}
