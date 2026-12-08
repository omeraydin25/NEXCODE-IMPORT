package redis

import (
	"context"
	"net/url"
	"testing"
	"time"

	"github.com/Azure/azure-sdk-for-go/sdk/azcore"
	"github.com/Azure/azure-sdk-for-go/sdk/azcore/policy"
	"github.com/golang-jwt/jwt/v5"
	"github.com/redis/go-redis/v9/auth"
	"github.com/stretchr/testify/require"

	"gitlab.com/gitlab-org/gitlab/workhorse/internal/config"
)

// Constructing a real managed-identity or default-azure provider eagerly
// acquires a token from the cloud, so only the routing decisions that do not
// reach out to the provider are unit tested here. Provider construction itself
// is exercised in an environment with connectivity.
func TestCredentialsProvider(t *testing.T) {
	t.Run("returns an error for an unknown provider", func(t *testing.T) {
		cp := &config.RedisCredentialsProvider{Provider: "bogus"}

		_, err := credentialsProvider(cp)
		require.ErrorContains(t, err, "unknown Redis credentials_provider")
	})

	t.Run("returns an error for an unknown azure auth_type", func(t *testing.T) {
		cp := &config.RedisCredentialsProvider{
			Provider: "azure",
			Azure:    &config.RedisAzureConfig{AuthType: "bogus"},
		}

		_, err := credentialsProvider(cp)
		require.ErrorContains(t, err, "unknown Redis azure auth_type")
	})
}

func TestAzureCredentialsProviderRejectsClientIDWithObjectID(t *testing.T) {
	_, err := azureCredentialsProvider(&config.RedisAzureConfig{
		ClientID: "client-id",
		ObjectID: "object-id",
	})
	require.ErrorContains(t, err, "client_id and object_id cannot both be set")
}

func TestAzureCredentialsProviderRejectsUnknownAuthTypeWithClientID(t *testing.T) {
	_, err := azureCredentialsProvider(&config.RedisAzureConfig{
		AuthType: "bogus",
		ClientID: "client-id",
	})
	require.ErrorContains(t, err, "unknown Redis azure auth_type")
}

type fakeTokenCredential struct {
	kind     string
	clientID string
	token    string
	scopes   []string
}

func (f *fakeTokenCredential) GetToken(_ context.Context, opts policy.TokenRequestOptions) (azcore.AccessToken, error) {
	f.scopes = opts.Scopes
	return azcore.AccessToken{Token: f.token, ExpiresOn: time.Now().Add(time.Hour)}, nil
}

var fakeAzureCredentials = azureCredentialFactory{
	workloadIdentity: func(clientID string) (azcore.TokenCredential, error) {
		return &fakeTokenCredential{kind: "workload", clientID: clientID}, nil
	},
	managedIdentity: func(clientID string) (azcore.TokenCredential, error) {
		return &fakeTokenCredential{kind: "managed", clientID: clientID}, nil
	},
}

func TestClientIDCredential(t *testing.T) {
	tests := []struct {
		name          string
		authType      string
		federatedFile string
		wantKind      string
	}{
		{name: "default with federated token file", authType: "", federatedFile: "/var/run/token", wantKind: "workload"},
		{name: "explicit default with federated token file", authType: "default", federatedFile: "/var/run/token", wantKind: "workload"},
		{name: "default without federated token file", authType: "", wantKind: "managed"},
		{name: "managed_identity ignores federated token file", authType: "managed_identity", federatedFile: "/var/run/token", wantKind: "managed"},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("AZURE_FEDERATED_TOKEN_FILE", tc.federatedFile)

			newCredential, err := clientIDCredential(tc.authType, "client-id", fakeAzureCredentials)
			require.NoError(t, err)

			cred, err := newCredential()
			require.NoError(t, err)

			fake := cred.(*fakeTokenCredential)
			require.Equal(t, tc.wantKind, fake.kind)
			require.Equal(t, "client-id", fake.clientID)
		})
	}
}

func TestTokenCredentialsProvider(t *testing.T) {
	token, err := jwt.NewWithClaims(jwt.SigningMethodHS256, jwt.MapClaims{"oid": "principal-id"}).SignedString([]byte("secret"))
	require.NoError(t, err)

	cred := &fakeTokenCredential{token: token}
	builds := 0
	newCredential := func() (azcore.TokenCredential, error) {
		builds++
		return cred, nil
	}

	provider, err := tokenCredentialsProvider(newCredential, []string{defaultRedisEntraScope})
	require.NoError(t, err)

	creds, unsubscribe, err := provider.Subscribe(&noopListener{})
	require.NoError(t, err)
	defer unsubscribe()

	username, password := creds.BasicAuth()
	require.Equal(t, "principal-id", username)
	require.Equal(t, token, password)
	require.Equal(t, []string{defaultRedisEntraScope}, cred.scopes)
	require.Equal(t, 1, builds)
}

type noopListener struct{}

func (*noopListener) OnNext(auth.Credentials) {}
func (*noopListener) OnError(error)           {}

func TestConfigureRedisRejectsCredentialsProviderWithoutTLS(t *testing.T) {
	u, err := url.Parse("redis://localhost:6379")
	require.NoError(t, err)

	cfg := &config.RedisConfig{
		URL:                 config.TomlURL{URL: *u},
		CredentialsProvider: &config.RedisCredentialsProvider{Provider: "azure"},
	}

	_, err = configureRedis(cfg)
	require.ErrorContains(t, err, "credentials_provider requires TLS")
}

func TestConfigureSentinelRejectsCredentialsProvider(t *testing.T) {
	cfg := &config.Config{
		Redis: &config.RedisConfig{
			CredentialsProvider: &config.RedisCredentialsProvider{Provider: "azure"},
		},
	}

	_, err := configureSentinel(cfg)
	require.ErrorContains(t, err, "not supported with Redis Sentinel")
}
