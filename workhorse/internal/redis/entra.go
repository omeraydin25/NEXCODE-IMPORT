package redis

import (
	"context"
	"errors"
	"fmt"
	"os"

	"github.com/Azure/azure-sdk-for-go/sdk/azcore"
	"github.com/Azure/azure-sdk-for-go/sdk/azcore/policy"
	"github.com/Azure/azure-sdk-for-go/sdk/azidentity"
	entraid "github.com/redis/go-redis-entraid"
	"github.com/redis/go-redis-entraid/identity"
	"github.com/redis/go-redis-entraid/manager"
	"github.com/redis/go-redis-entraid/shared"
	"github.com/redis/go-redis/v9/auth"

	"gitlab.com/gitlab-org/gitlab/workhorse/internal/config"
)

// defaultRedisEntraScope is the OAuth scope for Azure Cache for Redis.
const defaultRedisEntraScope = "https://redis.azure.com/.default"

// azureCredentialsProvider builds a streaming credentials provider that
// authenticates to Azure Cache for Redis with a Microsoft Entra token and
// refreshes it on live connections before it expires.
func azureCredentialsProvider(azure *config.RedisAzureConfig) (auth.StreamingCredentialsProvider, error) {
	// A bare `provider = "azure"` (no [azure] block) means a system-assigned
	// managed identity with the default scope.
	if azure == nil {
		azure = &config.RedisAzureConfig{}
	}

	scopes := []string{defaultRedisEntraScope}
	if azure.Scope != "" {
		scopes = []string{azure.Scope}
	}

	if azure.ClientID != "" {
		if azure.ObjectID != "" {
			return nil, errors.New("redis azure client_id and object_id cannot both be set")
		}

		newCredential, err := clientIDCredential(azure.AuthType, azure.ClientID, defaultAzureCredentials)
		if err != nil {
			return nil, err
		}

		return tokenCredentialsProvider(newCredential, scopes)
	}

	switch azure.AuthType {
	case "", "default":
		return entraid.NewDefaultAzureCredentialsProvider(entraid.DefaultAzureCredentialsProviderOptions{
			DefaultAzureIdentityProviderOptions: identity.DefaultAzureIdentityProviderOptions{
				Scopes: scopes,
			},
		})
	case "managed_identity":
		return managedIdentityProvider(azure, scopes)
	default:
		return nil, fmt.Errorf("unknown Redis azure auth_type: %q", azure.AuthType)
	}
}

func managedIdentityProvider(azure *config.RedisAzureConfig, scopes []string) (auth.StreamingCredentialsProvider, error) {
	// An explicit ObjectID selects a user-assigned identity; otherwise the
	// system-assigned identity is used.
	miType := identity.SystemAssignedIdentity
	if azure.ObjectID != "" {
		miType = identity.UserAssignedObjectID
	}

	return entraid.NewManagedIdentityCredentialsProvider(entraid.ManagedIdentityCredentialsProviderOptions{
		ManagedIdentityProviderOptions: identity.ManagedIdentityProviderOptions{
			ManagedIdentityType:  miType,
			UserAssignedObjectID: azure.ObjectID,
			Scopes:               scopes,
		},
	})
}

// azureCredentialFactory builds Azure credentials for a client ID. Tests
// replace it because real credentials reach out to Entra or IMDS.
type azureCredentialFactory struct {
	workloadIdentity func(clientID string) (azcore.TokenCredential, error)
	managedIdentity  func(clientID string) (azcore.TokenCredential, error)
}

var defaultAzureCredentials = azureCredentialFactory{
	workloadIdentity: func(clientID string) (azcore.TokenCredential, error) {
		return azidentity.NewWorkloadIdentityCredential(&azidentity.WorkloadIdentityCredentialOptions{ClientID: clientID})
	},
	managedIdentity: func(clientID string) (azcore.TokenCredential, error) {
		return azidentity.NewManagedIdentityCredential(&azidentity.ManagedIdentityCredentialOptions{ID: azidentity.ClientID(clientID)})
	},
}

// clientIDCredential picks the credential for a client ID: workload identity
// when a federated token file is present, otherwise managed identity.
// go-redis-entraid and DefaultAzureCredential cannot select an identity by
// client ID, so we build it here.
func clientIDCredential(authType, clientID string, factory azureCredentialFactory) (func() (azcore.TokenCredential, error), error) {
	workloadIdentity := func() (azcore.TokenCredential, error) { return factory.workloadIdentity(clientID) }
	managedIdentity := func() (azcore.TokenCredential, error) { return factory.managedIdentity(clientID) }

	switch authType {
	case "", "default":
		if os.Getenv("AZURE_FEDERATED_TOKEN_FILE") != "" {
			return workloadIdentity, nil
		}
		return managedIdentity, nil
	case "managed_identity":
		return managedIdentity, nil
	default:
		return nil, fmt.Errorf("unknown Redis azure auth_type: %q", authType)
	}
}

func tokenCredentialsProvider(newCredential func() (azcore.TokenCredential, error), scopes []string) (auth.StreamingCredentialsProvider, error) {
	idp := &tokenCredentialIdentityProvider{newCredential: newCredential, scopes: scopes}
	tokenManager, err := manager.NewTokenManager(idp, manager.TokenManagerOptions{})
	if err != nil {
		return nil, fmt.Errorf("cannot create token manager: %w", err)
	}

	return entraid.NewCredentialsProvider(tokenManager, entraid.CredentialsProviderOptions{})
}

// tokenCredentialIdentityProvider adapts an azcore.TokenCredential to the
// go-redis-entraid identity provider interface.
type tokenCredentialIdentityProvider struct {
	newCredential func() (azcore.TokenCredential, error)
	scopes        []string
}

func (p *tokenCredentialIdentityProvider) RequestToken(ctx context.Context) (shared.IdentityProviderResponse, error) {
	// A fresh credential skips MSAL's token cache, which would otherwise hand
	// back the old token until 5 minutes before expiry and delay the refresh.
	cred, err := p.newCredential()
	if err != nil {
		return nil, fmt.Errorf("failed to create azure credential: %w", err)
	}

	token, err := cred.GetToken(ctx, policy.TokenRequestOptions{Scopes: p.scopes})
	if err != nil {
		return nil, fmt.Errorf("failed to get token: %w", err)
	}

	return shared.NewIDPResponse(shared.ResponseTypeAccessToken, &token)
}
