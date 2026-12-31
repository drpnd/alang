# Certificates for the tests of lib/tls.al

Test keys only, made for `lib/tests/tls_check.py`; nothing else trusts
them. Never use them for a server that others reach.

- `ec-ca.pem`: a CA of P-256 (its key was thrown away after signing);
- `ec.pem`, `ec.key` (PKCS #8) and `ec-sec1.key` (SEC 1): a certificate of
  P-256 for `localhost` and `127.0.0.1`, signed by that CA, valid for 100
  years; `ec-chain.pem` is it and the CA;
- `p384-ca.pem`, `p384.pem`, `p384.key` (PKCS #8), `p384-sec1.key` (SEC 1)
  and `p384-chain.pem`: the same with P-384, signed with SHA-384;
- `mldsa-ca.pem`, `mldsa.pem`, `mldsa-chain.pem`: the same with ML-DSA-65;
  its key as OpenSSL writes it, the seed and the expanded key
  (`mldsa.key`), the seed alone (`mldsa-seed.key`) and the expanded key
  alone (`mldsa-priv.key`).

Made with OpenSSL 3.6:

    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
        -keyout ec-ca.key -out ec-ca.pem -days 36500 \
        -subj "/CN=alang test CA (P-256)" \
        -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign
    openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
        -keyout ec.key -out ec.csr -subj /CN=localhost
    openssl x509 -req -in ec.csr -CA ec-ca.pem -CAkey ec-ca.key -set_serial 2 \
        -out ec.pem -days 36500 -extfile leaf.ext   # SAN, serverAuth
    openssl ec -in ec.key -out ec-sec1.key

for P-384 the same with `ec_paramgen_curve:P-384` and `-sha384` (OpenSSL
3.6.5), and for ML-DSA-65 the same with `-newkey mldsa65`, then

    openssl pkey -in mldsa.key -provparam ml-dsa.output_formats=seed-only -out mldsa-seed.key
    openssl pkey -in mldsa.key -provparam ml-dsa.output_formats=priv-only -out mldsa-priv.key
