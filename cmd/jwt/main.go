// jwt はシナリオ用の ES256 鍵と JWT を作る。検証用途のみ。
//
//	jwt keygen            -> jwt/key.pem (秘密鍵) と jwt/jwks.json (gateway に渡す公開鍵)
//	jwt mint -sub alice -role viewer
package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"flag"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"time"
)

const (
	issuer   = "agent-gateway-playground"
	audience = "playground"
	kid      = "playground-1"
)

var b64 = base64.RawURLEncoding

func main() {
	if len(os.Args) < 2 {
		log.Fatal("usage: jwt keygen|mint [flags]")
	}
	fs := flag.NewFlagSet(os.Args[1], flag.ExitOnError)
	dir := fs.String("dir", "jwt", "key directory")
	sub := fs.String("sub", "alice", "subject")
	role := fs.String("role", "viewer", "role claim")
	ttl := fs.Duration("ttl", time.Hour, "token lifetime")
	fs.Parse(os.Args[2:])

	switch os.Args[1] {
	case "keygen":
		keygen(*dir)
	case "mint":
		fmt.Println(mint(*dir, *sub, *role, *ttl))
	default:
		log.Fatalf("unknown command %q", os.Args[1])
	}
}

func keygen(dir string) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		log.Fatal(err)
	}
	der, err := x509.MarshalECPrivateKey(key)
	if err != nil {
		log.Fatal(err)
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		log.Fatal(err)
	}
	must(os.WriteFile(filepath.Join(dir, "key.pem"), pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: der}), 0o600))
	x, y := key.PublicKey.X.FillBytes(make([]byte, 32)), key.PublicKey.Y.FillBytes(make([]byte, 32))
	jwks, _ := json.MarshalIndent(map[string]any{"keys": []map[string]string{{
		"use": "sig", "kty": "EC", "kid": kid, "crv": "P-256", "alg": "ES256",
		"x": b64.EncodeToString(x), "y": b64.EncodeToString(y),
	}}}, "", "  ")
	must(os.WriteFile(filepath.Join(dir, "jwks.json"), jwks, 0o644))
}

func mint(dir, sub, role string, ttl time.Duration) string {
	raw, err := os.ReadFile(filepath.Join(dir, "key.pem"))
	if err != nil {
		log.Fatal(err)
	}
	blk, _ := pem.Decode(raw)
	if blk == nil {
		log.Fatal("key.pem: no PEM block")
	}
	key, err := x509.ParseECPrivateKey(blk.Bytes)
	if err != nil {
		log.Fatal(err)
	}
	now := time.Now()
	h, _ := json.Marshal(map[string]string{"alg": "ES256", "typ": "JWT", "kid": kid})
	c, _ := json.Marshal(map[string]any{
		"iss": issuer, "aud": audience, "sub": sub, "role": role,
		"iat": now.Unix(), "exp": now.Add(ttl).Unix(),
	})
	signing := b64.EncodeToString(h) + "." + b64.EncodeToString(c)
	sum := sha256.Sum256([]byte(signing))
	r, s, err := ecdsa.Sign(rand.Reader, key, sum[:])
	if err != nil {
		log.Fatal(err)
	}
	// JWS の ES256 署名は DER ではなく r||s (各 32 byte)
	sig := append(r.FillBytes(make([]byte, 32)), s.FillBytes(make([]byte, 32))...)
	return signing + "." + b64.EncodeToString(sig)
}

func must(err error) {
	if err != nil {
		log.Fatal(err)
	}
}
