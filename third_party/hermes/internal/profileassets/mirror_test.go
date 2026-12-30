package profileassets

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/majd/hermes/internal/httpfile"
)

// A network that refuses Apple's first host still gets the image from the second.
func TestFetchFallsBackToTheOtherHost(t *testing.T) {
	refuses := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusForbidden) }))
	defer refuses.Close()
	serves := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Range", "bytes 0-0/100")
		w.WriteHeader(http.StatusPartialContent)
	}))
	defer serves.Close()
	open := func(ctx context.Context, client *http.Client, url string) (Paths, error) {
		file, err := httpfile.Open(ctx, client, url, 0)
		if err != nil {
			return Paths{}, err
		}
		return Paths{Build: url, Version: string(rune(file.Size()))}, nil
	}
	paths, err := fetchFrom(context.Background(), http.DefaultClient, []string{refuses.URL, serves.URL}, open)
	if err != nil || paths.Build != serves.URL {
		t.Fatalf("got %+v, %v", paths, err)
	}
	if _, err = fetchFrom(context.Background(), http.DefaultClient, []string{refuses.URL}, open); err == nil || !strings.Contains(err.Error(), "403") {
		t.Fatalf("got %v", err)
	}
}
