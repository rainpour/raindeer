// Runs PBKDF2-HMAC-SHA256 on 32 bytes in chunks as fast as one core can. Browsers run the same chain natively.
// "chain LENGTH" reads a hex start per line and writes its hex end after LENGTH iterations.
// "speed" writes how many iterations a second one core makes.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifdef __APPLE__
#include <CommonCrypto/CommonKeyDerivation.h>
#define PBKDF2_32(in, iterations, out) \
  CCKeyDerivationPBKDF(kCCPBKDF2, (const char *)(in), 32, SALT, strlen((const char *)SALT), kCCPRFHmacAlgSHA256, (iterations), (out), 32)
#else
#include <openssl/evp.h>
#define PBKDF2_32(in, iterations, out) \
  PKCS5_PBKDF2_HMAC((const char *)(in), 32, SALT, strlen((const char *)SALT), (iterations), EVP_sha256(), 32, (out))
#endif

// Each chunk's output is the next chunk's password so progress can be saved between chunks.
#define CHUNK_LENGTH 1000000ULL
static const unsigned char SALT[] = "raindeer-switch-step";

static void hash_chain(unsigned char *hash, unsigned long long length) {
  unsigned char next[32];
  for (unsigned long long done = 0; done < length; done += CHUNK_LENGTH) {
    unsigned long long chunk = length - done;
    if (chunk > CHUNK_LENGTH) chunk = CHUNK_LENGTH;
    PBKDF2_32(hash, (unsigned int)chunk, next);
    memcpy(hash, next, 32);
  }
}

static int read_hex(const char *hex, unsigned char *bytes) {
  for (int i = 0; i < 32; i++) {
    if (sscanf(hex + i * 2, "%2hhx", &bytes[i]) != 1) return 0;
  }
  return 1;
}

static double seconds_now(void) {
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return now.tv_sec + now.tv_nsec / 1e9;
}

int main(int argc, char **argv) {
  unsigned char hash[32] = {0};

  if (argc == 2 && strcmp(argv[1], "speed") == 0) {
    unsigned long long count = 0;
    double started = seconds_now();
    while (seconds_now() - started < 1.0) {
      hash_chain(hash, 100000);
      count += 100000;
    }
    printf("%.0f\n", count / (seconds_now() - started));
    return 0;
  }

  if (argc != 3 || strcmp(argv[1], "chain") != 0) {
    fprintf(stderr, "Usage: chain LENGTH or speed\n");
    return 1;
  }

  unsigned long long length = strtoull(argv[2], NULL, 10);
  char line[128];
  while (fgets(line, sizeof(line), stdin)) {
    if (!read_hex(line, hash)) {
      fprintf(stderr, "Expected 64 hex characters\n");
      return 1;
    }
    hash_chain(hash, length);
    for (int i = 0; i < 32; i++) printf("%02x", hash[i]);
    printf("\n");
    fflush(stdout);
  }
  return 0;
}
