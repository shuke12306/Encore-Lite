// encore-decrypt <app-path> <out-dir>
//
// Produces a decrypted copy of an installed .app at <out-dir>/<app-name>, using the
// vendored hermes v5 FairPlay decryptor (third_party/hermes). It packages the .app into
// an IPA, runs hermes against it (reusing the device's StoreServices session, which
// encore-patch supplies through the HERMES_TOKEN/HERMES_DSID/HERMES_STOREFRONT
// environment), and extracts the decrypted app back out. hermes itself is fetched on
// demand (HERMES_URL) and cached (HERMES_BIN) so it is not bundled in the package.
package main

/*
#include <errno.h>
#include <stdint.h>
extern int memorystatus_control(uint32_t command, int32_t pid, uint32_t flags, void *buffer, size_t size);
// 6: set the task limit, as raiseMemoryLimit in patcher/main.mm does. 0 or errno.
static int raise_limit(int32_t pid, uint32_t megabytes) { return memorystatus_control(6, pid, megabytes, 0, 0) ? errno : 0; }
*/
import "C"

import (
	"archive/zip"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"
	"time"
)

func main() {
	if len(os.Args) != 3 {
		fmt.Fprintln(os.Stderr, "usage: encore-decrypt <app-path> <out-dir>")
		os.Exit(2)
	}
	// A group of its own, so that encore-patch can end hermes together with this when the user presses Stop.
	_ = syscall.Setpgid(0, 0)
	appPath := filepath.Clean(os.Args[1])
	outDir := os.Args[2]
	appName := filepath.Base(appPath)
	tmpIPA := filepath.Join(outDir, ".encore-enc.ipa")
	decIPA := filepath.Join(outDir, ".encore-dec.ipa")
	defer os.Remove(tmpIPA)
	defer os.Remove(decIPA)

	fmt.Println("encore-decrypt: packaging", appName)
	if err := packIPA(appPath, tmpIPA); err != nil {
		fatal("package: %v", err)
	}
	hermes, err := ensureHermes()
	if err != nil {
		fatal("hermes: %v", err)
	}
	fmt.Println("encore-decrypt: decrypting with hermes")
	cmd := exec.Command(hermes, "-o", decIPA, tmpIPA)
	cmd.Env = os.Environ() // HERMES_TOKEN / HERMES_DSID / HERMES_STOREFRONT set by encore-patch
	var said tail
	cmd.Stdout, cmd.Stderr = os.Stdout, io.MultiWriter(os.Stderr, &said)
	if err := cmd.Start(); err != nil {
		fatal("hermes: %v", err)
	}
	// The children of a launchd job are killed at a few megabytes; the emulation needs several hundred.
	if e := C.raise_limit(C.int32_t(cmd.Process.Pid), 1200); e != 0 {
		fmt.Println("encore-decrypt: could not raise the memory limit:", syscall.Errno(e))
	}
	if err := cmd.Wait(); err != nil {
		if text := said.lastError(); text != "" {
			fatal("%s", text)
		}
		fatal("hermes decrypt: %v", err)
	}
	fmt.Println("encore-decrypt: extracting decrypted app")
	if err := extractApp(decIPA, appName, filepath.Join(outDir, appName)); err != nil {
		fatal("extract: %v", err)
	}
	fmt.Println("encore-decrypt: done")
}

// packIPA zips an .app into Payload/<name>.app inside an IPA (stored, no compression).
func packIPA(appDir, out string) error {
	f, err := os.Create(out)
	if err != nil {
		return err
	}
	defer f.Close()
	zw := zip.NewWriter(f)
	root := filepath.Dir(appDir)
	base := filepath.Base(appDir)
	err = filepath.Walk(appDir, func(path string, info os.FileInfo, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(root, path)
		if err != nil {
			return err
		}
		name := "Payload/" + rel
		if info.IsDir() {
			if rel != base {
				_, err = zw.Create(name + "/")
			}
			return err
		}
		if info.Mode()&os.ModeSymlink != 0 {
			return nil
		}
		hdr, err := zip.FileInfoHeader(info)
		if err != nil {
			return err
		}
		hdr.Name, hdr.Method = name, zip.Store
		w, err := zw.CreateHeader(hdr)
		if err != nil {
			return err
		}
		in, err := os.Open(path)
		if err != nil {
			return err
		}
		defer in.Close()
		_, err = io.Copy(w, in)
		return err
	})
	if err != nil {
		return err
	}
	return zw.Close()
}

// extractApp writes Payload/<appName>/... from the decrypted IPA into dest.
func extractApp(ipa, appName, dest string) error {
	zr, err := zip.OpenReader(ipa)
	if err != nil {
		return err
	}
	defer zr.Close()
	prefix := "Payload/" + appName + "/"
	wrote := false
	for _, f := range zr.File {
		if !strings.HasPrefix(f.Name, prefix) {
			continue
		}
		rel := f.Name[len(prefix):]
		target := filepath.Join(dest, rel)
		if strings.HasSuffix(f.Name, "/") {
			if err := os.MkdirAll(target, 0o755); err != nil {
				return err
			}
			continue
		}
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return err
		}
		if err := copyMember(f, target); err != nil {
			return err
		}
		wrote = true
	}
	if !wrote {
		return fmt.Errorf("decrypted IPA has no %s", prefix)
	}
	return nil
}

func copyMember(f *zip.File, target string) error {
	rc, err := f.Open()
	if err != nil {
		return err
	}
	defer rc.Close()
	out, err := os.OpenFile(target, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, f.Mode()|0o200)
	if err != nil {
		return err
	}
	defer out.Close()
	_, err = io.Copy(out, rc)
	return err
}

// ensureHermes returns the cached hermes path (HERMES_BIN), downloading it from
// HERMES_URL on first use. The hosted binary is already signed with its JIT
// entitlements, so no on-device signing is needed.
func ensureHermes() (string, error) {
	bin := os.Getenv("HERMES_BIN")
	if bin == "" {
		return "", fmt.Errorf("HERMES_BIN is not set")
	}
	want := os.Getenv("HERMES_SHA256")
	have, err := digestOf(bin)
	if err == nil && (want == "" || strings.EqualFold(want, have)) {
		return bin, nil
	}
	// An older hermes is there: it is better than none if the new one cannot be had.
	older := err == nil
	for attempt := 0; ; attempt++ {
		if err = download(bin, want); err == nil {
			return bin, nil
		}
		if attempt == 2 {
			break
		}
		time.Sleep(time.Duration(attempt+1) * 2 * time.Second)
	}
	if older {
		fmt.Println("encore-decrypt: keeping the older hermes:", err)
		return bin, nil
	}
	return "", err
}

func digestOf(path string) (string, error) {
	file, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer file.Close()
	hasher := sha256.New()
	if n, err := io.Copy(hasher, file); err != nil || n == 0 {
		return "", fmt.Errorf("%s cannot be read", path)
	}
	return hex.EncodeToString(hasher.Sum(nil)), nil
}

func download(bin, want string) error {
	url := os.Getenv("HERMES_URL")
	if url == "" {
		return fmt.Errorf("hermes is not installed and HERMES_URL is not set")
	}
	fmt.Println("encore-decrypt: downloading hermes from", url)
	if err := os.MkdirAll(filepath.Dir(bin), 0o755); err != nil {
		return err
	}
	client := &http.Client{Timeout: 10 * time.Minute}
	resp, err := client.Get(url)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("download hermes: HTTP %d", resp.StatusCode)
	}
	tmp := bin + ".part"
	out, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o755)
	if err != nil {
		return err
	}
	hasher := sha256.New()
	if _, err := io.Copy(io.MultiWriter(out, hasher), resp.Body); err != nil {
		out.Close()
		os.Remove(tmp)
		return err
	}
	out.Close()
	if want != "" && !strings.EqualFold(want, hex.EncodeToString(hasher.Sum(nil))) {
		os.Remove(tmp)
		return fmt.Errorf("hermes download failed checksum")
	}
	if err := os.Rename(tmp, bin); err != nil {
		return err
	}
	return nil
}

// tail keeps the end of what hermes says on stderr.
type tail struct{ text []byte }

func (t *tail) Write(data []byte) (int, error) {
	t.text = append(t.text, data...)
	if len(t.text) > 8<<10 {
		t.text = t.text[len(t.text)-8<<10:]
	}
	return len(data), nil
}

func (t *tail) lastError() string {
	if at := strings.LastIndex(string(t.text), "error: "); at >= 0 {
		return strings.TrimSpace(string(t.text[at+len("error: "):]))
	}
	return ""
}

var queries = regexp.MustCompile(`\?[^\s"]*`)

// reason says in a few words what went wrong, for the control app. Addresses lose what follows "?", which can be about the account.
func reason(text string) string {
	text = strings.Join(strings.Fields(queries.ReplaceAllString(text, "")), " ")
	has := func(parts ...string) bool {
		for _, part := range parts {
			if strings.Contains(text, part) {
				return true
			}
		}
		return false
	}
	switch {
	case has("does not own this IPA"):
		return "the app was downloaded with another Apple ID"
	case has("machine authorization was rejected"):
		return "Apple did not authorize this device for the Apple ID"
	case has("restore image", "remote image") && has("403", "404", "451"):
		return "this network refuses Apple's download server; try another one, or turn the VPN off or on"
	case has("no such host", "connection refused", "connection reset", "timeout", "network is unreachable", "no route to host", "Client.Timeout", "EOF"):
		return "a download did not finish; check the connection and try again"
	case has("no space left"):
		return "not enough free space"
	case has("signal: killed"):
		return "iOS stopped it, probably because memory was short"
	}
	if runes := []rune(text); len(runes) > 160 {
		text = string(runes[:160]) + "…"
	}
	return text
}

func fatal(format string, args ...any) {
	text := fmt.Sprintf(format, args...)
	fmt.Fprintln(os.Stderr, "encore-decrypt: "+queries.ReplaceAllString(text, ""))
	fmt.Println("encore-decrypt: reason: " + reason(text)) // encore-patch reads this line
	os.Exit(1)
}
