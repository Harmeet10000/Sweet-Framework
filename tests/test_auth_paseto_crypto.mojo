"""Known-answer and tampering tests for the pure-Mojo crypto core.

Every primitive is pinned to exact published vectors: RFC 7693 BLAKE2b
(including the keyed 64-byte-key empty-input KAT), FIPS 180-4 SHA-256/
SHA-512 examples, RFC 4231 HMAC cases 1-4, draft-irtf-cfrg-xchacha
HChaCha20 and XChaCha20 A.2.1/A.2.2 (counters 0 and 1), RFC 8032
Ed25519 tests 1-3, and the PASETO v4 test set (4-E-1/5/7/9, 4-S-1/2/3,
plus expect-fail 4-F-4/4-F-5). Adversarial cases cover bit flips,
S >= L malleability, small-order and non-canonical points, pad-bit
Base64URL variants, footer/implicit-assertion swaps, and the
v4.local. / v4.public. prefix confusion.
"""

from std.testing import assert_equal, assert_false, assert_true

from sweet.auth.blake2b import blake2b, blake2b_keyed
from sweet.auth.sha256 import hmac_sha256, hmac_sha512, sha256, sha512
from sweet.auth.xchacha20 import hchacha20, xchacha20_xor
from sweet.auth.ed25519 import ed25519_public_key, ed25519_sign, ed25519_verify
from sweet.auth.paseto import (
    b64url_decode_strict,
    b64url_encode,
    paseto_v4_local_open_ex,
    paseto_v4_local_seal,
    paseto_v4_public_open_ex,
    paseto_v4_public_sign,
)


def _hb(text: String) -> List[UInt8]:
    var raw = text.as_bytes()
    var out = List[UInt8](capacity=len(raw) // 2)
    var i = 0
    while i + 1 < len(raw):
        var hi = Int(raw[i])
        var lo = Int(raw[i + 1])
        var hv = hi - 48
        if hi > 57:
            if hi >= 97:
                hv = hi - 87
            else:
                hv = hi - 55
        var lv = lo - 48
        if lo > 57:
            if lo >= 97:
                lv = lo - 87
            else:
                lv = lo - 55
        out.append(UInt8((hv << 4) | lv))
        i += 2
    return out^


def _hex(data: List[UInt8]) -> String:
    var digits = "0123456789abcdef"
    var d = digits.as_bytes()
    var out = String()
    for i in range(len(data)):
        out += String(chr(Int(d[Int(data[i] >> UInt8(4))])))
        out += String(chr(Int(d[Int(data[i] & UInt8(15))])))
    return out^


def _sb(text: String) -> List[UInt8]:
    var raw = text.as_bytes()
    var out = List[UInt8](capacity=len(raw))
    for i in range(len(raw)):
        out.append(raw[i])
    return out^


def _str_of(data: List[UInt8]) -> String:
    var out = String()
    for i in range(len(data)):
        out += String(chr(Int(data[i])))
    return out^


def _rep(byte: UInt8, count: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=count)
    for _ in range(count):
        out.append(byte)
    return out^


def _seq(start: Int, count: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=count)
    for i in range(count):
        out.append(UInt8(start + i))
    return out^


def _cat(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(a) + len(b))
    for i in range(len(a)):
        out.append(a[i])
    for i in range(len(b)):
        out.append(b[i])
    return out^


def _flip(data: List[UInt8], pos: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=len(data))
    for i in range(len(data)):
        out.append(data[i] ^ UInt8(1) if i == pos else data[i])
    return out^


def _add32(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8](capacity=32)
    var carry = 0
    for i in range(32):
        var t = Int(a[i]) + Int(b[i]) + carry
        out.append(UInt8(t & 0xFF))
        carry = t >> 8
    return out^


def _tamper_char(text: String, pos: Int) -> String:
    var raw = _sb(text)
    raw[pos] = UInt8(65) if raw[pos] != UInt8(65) else UInt8(66)
    return _str_of(raw)


def _dot_positions(text: String) -> List[Int]:
    var raw = text.as_bytes()
    var out = List[Int]()
    for i in range(len(raw)):
        if raw[i] == UInt8(46):
            out.append(i)
    return out^


def _flip_pad_bit(text: String) -> String:
    # Flip the low bit of the last payload-segment char. The tokens used
    # here have a payload length that is not a multiple of 3, so that
    # bit is a pad bit and must be zero in canonical encoding.
    var alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    var alpha = alphabet.as_bytes()
    var dots = _dot_positions(text)
    var payload_end = text.byte_length() - 1
    if len(dots) > 2:
        payload_end = dots[2] - 1
    var raw = _sb(text)
    var cur = raw[payload_end]
    var val = 0
    for i in range(64):
        if alpha[i] == cur:
            val = i
    raw[payload_end] = alpha[val ^ 1]
    return _str_of(raw)


# ----------------------------------------------------------------------
# BLAKE2b (RFC 7693 + keyed KAT)
# ----------------------------------------------------------------------


def test_blake2b() raises:
    assert_equal(
        _hex(blake2b(_sb(""), 64)),
        "786a02f742015903c6c6fd852552d272912f4740e15847618a86e217f71f5419"
        "d25e1031afee585313896444934eb04b903a685b1448b755d56f701afe9be2ce",
    )
    assert_equal(
        _hex(blake2b(_sb("abc"), 64)),
        "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d1"
        "7d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923",
    )
    assert_equal(
        _hex(blake2b(_sb("abc"), 32)),
        "bddd813c634239723171ef3fee98579b94964e3bb1cb3e427262c8c068d52319",
    )
    # Keyed KAT: 64-byte key 00..3f, empty input, 64-byte digest.
    assert_equal(
        _hex(blake2b_keyed(_seq(0, 64), _sb(""), 64)),
        "10ebb67700b1868efb4417987acf4690ae9d972fb7a590c2f02871799aaa4786"
        "b5e996e8f0f4eb981fc214b005f42d2ff4233499391653df7aefcbc13fc51568",
    )
    # Keyed mode must change the digest vs unkeyed for the same input.
    assert_false(
        _hex(blake2b_keyed(_sb("key"), _sb("abc"), 32))
        == _hex(blake2b(_sb("abc"), 32))
    )
    # Length guards.
    assert_equal(len(blake2b(_sb("abc"), 0)), 0)
    assert_equal(len(blake2b(_sb("abc"), 65)), 0)
    assert_equal(len(blake2b_keyed(_rep(UInt8(1), 65), _sb("abc"), 32)), 0)
    assert_equal(len(blake2b(_sb("abc"), 1)), 1)
    assert_equal(len(blake2b(_sb("abc"), 64)), 64)


# ----------------------------------------------------------------------
# SHA-256 / SHA-512 (FIPS 180-4) and HMAC (RFC 4231)
# ----------------------------------------------------------------------


def test_sha2_and_hmac() raises:
    assert_equal(
        _hex(sha256(_sb(""))),
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    )
    assert_equal(
        _hex(sha256(_sb("abc"))),
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    )
    # 448-bit (56-byte) message: padding crosses into a second block.
    assert_equal(
        _hex(sha256(_sb("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"))),
        "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
    )
    assert_equal(
        _hex(sha512(_sb(""))),
        "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce"
        "47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e",
    )
    assert_equal(
        _hex(sha512(_sb("abc"))),
        "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a"
        "2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
    )
    # RFC 4231 HMAC-SHA256 cases 1-4.
    assert_equal(
        _hex(hmac_sha256(_rep(UInt8(0x0B), 20), _sb("Hi There"))),
        "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7",
    )
    assert_equal(
        _hex(hmac_sha256(_sb("Jefe"), _sb("what do ya want for nothing?"))),
        "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843",
    )
    assert_equal(
        _hex(hmac_sha256(_rep(UInt8(0xAA), 20), _rep(UInt8(0xDD), 50))),
        "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe",
    )
    assert_equal(
        _hex(hmac_sha256(_seq(1, 25), _rep(UInt8(0xCD), 50))),
        "82558a389a443c0ea4cc819899f2083a85f0faa3e578f8077a2e3ff46729665b",
    )
    # RFC 4231 HMAC-SHA512 cases 1-2 (same keys/inputs).
    assert_equal(
        _hex(hmac_sha512(_rep(UInt8(0x0B), 20), _sb("Hi There"))),
        "87aa7cdea5ef619d4ff0b4241a1d6cb02379f4e2ce4ec2787ad0b30545e17cde"
        "daa833b7d6b8a702038b274eaea3f4e4be9d914eeb61f1702e696c203a126854",
    )
    assert_equal(
        _hex(hmac_sha512(_sb("Jefe"), _sb("what do ya want for nothing?"))),
        "164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549"
        "758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737",
    )


# ----------------------------------------------------------------------
# HChaCha20 / XChaCha20 (draft-irtf-cfrg-xchacha A.2)
# ----------------------------------------------------------------------


def test_xchacha20() raises:
    var hk = _seq(0, 32)
    var hn = _hb("000000090000004a0000000031415927")
    assert_equal(len(hn), 16)
    assert_equal(
        _hex(hchacha20(hk, hn)),
        "82413b4227b27bfed30e42508a877d73a0f9e4d58a74a853c12ec41326d3ecdc",
    )
    var key = _seq(0x80, 32)
    var nonce = _hb("404142434445464748494a4b4c4d4e4f5051525354555658")
    assert_equal(len(nonce), 24)
    var pt = _sb(
        "The dhole (pronounced \"dole\") is also known as the Asiatic wild"
        " dog, red dog, and whistling dog. It is about the size of a German"
        " shepherd but looks more like a long-legged fox. This highly"
        " elusive and skilled jumper is classified with wolves, coyotes,"
        " jackals, and foxes in the taxonomic family Canidae."
    )
    assert_equal(len(pt), 304)
    var ct0_hex = (
        "4559abba4e48c16102e8bb2c05e6947f50a786de162f9b0b7e592a9b53d0d4e9"
        "8d8d6410d540a1a6375b26d80dace4fab52384c731acbf16a5923c0c48d3575d"
        "4d0d2c673b666faa731061277701093a6bf7a158a8864292a41c48e3a9b4c0da"
        "ece0f8d98d0d7e05b37a307bbb66333164ec9e1b24ea0d6c3ffddcec4f68e74"
        "43056193a03c810e11344ca06d8ed8a2bfb1e8d48cfa6bc0eb4e2464b748142"
        "407c9f431aee769960e15ba8b96890466ef2457599852385c661f752ce20f9da"
        "0c09ab6b19df74e76a95967446f8d0fd415e7bee2a12a114c20eb5292ae7a34"
        "9ae577820d5520a1f3fb62a17ce6a7e68fa7c79111d8860920bc048ef43fe84"
        "486ccb87c25f0ae045f0cce1e7989a9aa220a28bdd4827e751a24a6d5c62d79"
        "0a66393b93111c1a55dd7421a10184974c7c5"
    )
    var ct1_hex = (
        "7d0a2e6b7f7c65a236542630294e063b7ab9b555a5d5149aa21e4ae1e4fbce87"
        "ecc8e08a8b5e350abe622b2ffa617b202cfad72032a3037e76ffdcdc4376ee05"
        "3a190d7e46ca1de04144850381b9cb29f051915386b8a710b8ac4d027b8b050f"
        "7cba5854e028d564e453b8a968824173fc16488b8970cac828f11ae53cabd201"
        "12f87107df24ee6183d2274fe4c8b1485534ef2c5fbc1ec24bfc3663efaa08bc"
        "047d29d25043532db8391a8a3d776bf4372a6955827ccb0cdd4af403a7ce4c6"
        "3d595c75a43e045f0cce1f29c8b93bd65afc5974922f214a40b7c402cdb91ae"
        "73c0b63615cdad0480680f16515a7ace9d39236464328a37743ffc28f4ddb324"
        "f4d0f5bbdc270c65b1749a6efff1fbaa09536175ccd29fb9e6057b307320d316"
        "838a9c71f70b5b5907a66f7ea49aadc409"
    )
    var ct0 = xchacha20_xor(key, nonce, UInt32(0), pt)
    assert_equal(_hex(ct0), ct0_hex)
    var ct1 = xchacha20_xor(key, nonce, UInt32(1), pt)
    assert_equal(_hex(ct1), ct1_hex)
    # XOR is symmetric: decrypting counter-0 output restores plaintext.
    assert_equal(_hex(xchacha20_xor(key, nonce, UInt32(0), ct0)), _hex(pt))
    # Length guards.
    assert_equal(len(xchacha20_xor(_sb("short"), nonce, UInt32(0), pt)), 0)
    assert_equal(len(xchacha20_xor(key, _sb("short"), UInt32(0), pt)), 0)
    assert_equal(len(hchacha20(key, _sb("short"))), 0)


# ----------------------------------------------------------------------
# Ed25519 (RFC 8032 section 7.1 tests 1-3) + adversarial cases
# ----------------------------------------------------------------------


def _check_ed_vector(seed_hex: String, pub_hex: String, msg: List[UInt8], sig_hex: String) raises -> List[UInt8]:
    var seed = _hb(seed_hex)
    var pub = _hb(pub_hex)
    assert_equal(len(seed), 32)
    assert_equal(len(pub), 32)
    assert_equal(_hex(ed25519_public_key(seed)), pub_hex)
    var sig = ed25519_sign(seed, msg)
    assert_equal(_hex(sig), sig_hex)
    assert_true(ed25519_verify(pub, msg, sig))
    return sig^


def test_ed25519_vectors() raises:
    var sig1 = _check_ed_vector(
        "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60",
        "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a",
        _sb(""),
        "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155"
        "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b",
    )
    var sig2 = _check_ed_vector(
        "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb",
        "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
        _hb("72"),
        "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da"
        "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00",
    )
    _ = sig2
    var sig3 = _check_ed_vector(
        "c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7",
        "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025",
        _hb("af82"),
        "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac"
        "18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a",
    )
    _ = sig3

    var pub1 = _hb("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
    var pub2 = _hb("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c")
    var empty = _sb("")

    # Bit flips in R and in S both break verification.
    assert_false(ed25519_verify(pub1, empty, _flip(sig1, 0)))
    assert_false(ed25519_verify(pub1, empty, _flip(sig1, 40)))
    # Wrong public key.
    assert_false(ed25519_verify(pub2, empty, sig1))
    # Wrong message.
    assert_false(ed25519_verify(pub1, _sb("x"), sig1))

    var r_part = List[UInt8]()
    for i in range(32):
        r_part.append(sig1[i])
    var s_part = List[UInt8]()
    for i in range(32):
        s_part.append(sig1[32 + i])
    var l_bytes = _hb(
        "edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010"
    )
    assert_equal(len(l_bytes), 32)
    # S = L exactly: rejected by the non-malleable range check.
    assert_false(ed25519_verify(pub1, empty, _cat(r_part, l_bytes)))
    # S + L (same scalar mod L, out of range encoding): also rejected.
    var s_plus_l = _add32(s_part, l_bytes)
    assert_false(ed25519_verify(pub1, empty, _cat(r_part, s_plus_l)))

    # Small-order identity encoding 01 00..00 as public key: rejected.
    var identity = _rep(UInt8(0), 32)
    identity[0] = UInt8(1)
    assert_false(ed25519_verify(identity, empty, sig1))
    # Small-order identity as R: rejected regardless of S.
    assert_false(ed25519_verify(pub1, empty, _cat(identity, s_part)))

    # Non-canonical y = p encoding as public key: rejected.
    var y_is_p = _rep(UInt8(0xFF), 32)
    y_is_p[0] = UInt8(0xED)
    y_is_p[31] = UInt8(0x7F)
    assert_false(ed25519_verify(y_is_p, empty, sig1))

    # x = 0 with sign bit 1 (y = 1, top bit set): rejected.
    var neg_zero = _rep(UInt8(0), 32)
    neg_zero[0] = UInt8(1)
    neg_zero[31] = UInt8(0x80)
    assert_false(ed25519_verify(neg_zero, empty, sig1))

    # Length guards.
    assert_false(ed25519_verify(_sb("short"), empty, sig1))
    assert_false(ed25519_verify(pub1, empty, _sb("short")))
    assert_equal(len(ed25519_public_key(_sb("short"))), 0)
    assert_equal(len(ed25519_sign(_sb("short"), empty)), 0)


# ----------------------------------------------------------------------
# Strict Base64URL codec
# ----------------------------------------------------------------------


def test_b64url_strict() raises:
    var d_aa = b64url_decode_strict("AA")
    assert_true(d_aa.ok)
    assert_equal(len(d_aa.data), 1)
    assert_equal(Int(d_aa.data[0]), 0)
    # Non-zero pad bits in the final char are rejected.
    assert_false(b64url_decode_strict("AB").ok)
    var d_aaa = b64url_decode_strict("AAA")
    assert_true(d_aaa.ok)
    assert_equal(len(d_aaa.data), 2)
    assert_false(b64url_decode_strict("AAB").ok)
    var d_aaaa = b64url_decode_strict("AAAA")
    assert_true(d_aaaa.ok)
    assert_equal(len(d_aaaa.data), 3)
    # Padding, dangling single char, whitespace, foreign alphabet.
    assert_false(b64url_decode_strict("AA==").ok)
    assert_false(b64url_decode_strict("A").ok)
    assert_false(b64url_decode_strict("A A").ok)
    assert_false(b64url_decode_strict("AA+A").ok)
    assert_false(b64url_decode_strict("AA/A").ok)
    var d_empty = b64url_decode_strict("")
    assert_true(d_empty.ok)
    assert_equal(len(d_empty.data), 0)
    # URL-safe alphabet bytes FB FF encode as "-_8" and round-trip.
    var raw = List[UInt8]()
    raw.append(UInt8(0xFB))
    raw.append(UInt8(0xFF))
    assert_equal(b64url_encode(raw), "-_8")
    var round_trip = b64url_decode_strict("-_8")
    assert_true(round_trip.ok)
    assert_equal(_hex(round_trip.data), "fbff")


# ----------------------------------------------------------------------
# PASETO v4.local vectors (4-E-1/5/7/9, 4-F-4/5)
# ----------------------------------------------------------------------


def test_paseto_local_vectors() raises:
    var key = _seq(0x70, 32)
    var kid_footer = _sb("{\"kid\":\"zVhMiPBP9fRf2snEcT7gFTioeA9COcNy9DfgL1W60haN\"}")
    var secret_pt = _sb("{\"data\":\"this is a secret message\",\"exp\":\"2022-01-01T00:00:00+00:00\"}")
    var hidden_pt = _sb("{\"data\":\"this is a hidden message\",\"exp\":\"2022-01-01T00:00:00+00:00\"}")
    var nonce_zero = _rep(UInt8(0), 32)
    var nonce_a = _hb("df654812bac492663825520ba2f6e67cf5ca5bdc13d4e7507a98cc4c2fcc3ad8")
    assert_equal(len(nonce_a), 32)

    # 4-E-1: no footer, no implicit assertion, zero nonce.
    var tok1 = paseto_v4_local_seal(key, secret_pt, _sb(""), _sb(""), nonce_zero)
    assert_equal(
        tok1,
        "v4.local.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAr68PS4AXe7If_ZgesdkUMvSwscFlAl1pk5HC0e8kApeaqMfGo_7OpBnwJOAbY9V7WU6abu74MmcUE8YWAiaArVI8XJ5hOb_4v9RmDkneN0S92dx0OW4pgy7omxgf3S8c3LlQg",
    )
    var open1 = paseto_v4_local_open_ex(key, tok1, _sb(""))
    assert_true(open1.ok)
    assert_equal(_str_of(open1.message), _str_of(secret_pt))

    # 4-E-5: kid footer enters PAE.
    var tok5 = paseto_v4_local_seal(key, secret_pt, kid_footer, _sb(""), nonce_a)
    assert_equal(
        tok5,
        "v4.local.32VIErrEkmY4JVILovbmfPXKW9wT1OdQepjMTC_MOtjA4kiqw7_tcaOM5GNEcnTxl60WkwMsYXw6FSNb_UdJPXjpzm0KW9ojM5f4O2mRvE2IcweP-PRdoHjd5-RHCiExR1IK6t4x-RMNXtQNbz7FvFZ_G-lFpk5RG3EOrwDL6CgDqcerSQ.eyJraWQiOiJ6VmhNaVBCUDlmUmYyc25FY1Q3Z0ZUaW9lQTlDT2NOeTlEZmdMMVc2MGhhTiJ9",
    )
    var open5 = paseto_v4_local_open_ex(key, tok5, _sb(""))
    assert_true(open5.ok)
    assert_equal(_str_of(open5.message), _str_of(secret_pt))

    # 4-E-7: footer plus implicit assertion both enter PAE.
    var implicit7 = _sb("{\"test-vector\":\"4-E-7\"}")
    var tok7 = paseto_v4_local_seal(key, secret_pt, kid_footer, implicit7, nonce_a)
    assert_equal(
        tok7,
        "v4.local.32VIErrEkmY4JVILovbmfPXKW9wT1OdQepjMTC_MOtjA4kiqw7_tcaOM5GNEcnTxl60WkwMsYXw6FSNb_UdJPXjpzm0KW9ojM5f4O2mRvE2IcweP-PRdoHjd5-RHCiExR1IK6t40KCCWLA7GYL9KFHzKlwY9_RnIfRrMQpueydLEAZGGcA.eyJraWQiOiJ6VmhNaVBCUDlmUmYyc25FY1Q3Z0ZUaW9lQTlDT2NOeTlEZmdMMVc2MGhhTiJ9",
    )
    var open7 = paseto_v4_local_open_ex(key, tok7, implicit7)
    assert_true(open7.ok)
    assert_equal(_str_of(open7.message), _str_of(secret_pt))
    # Same token under the wrong implicit assertion must fail.
    assert_false(paseto_v4_local_open_ex(key, tok7, _sb("")).ok)

    # 4-E-9: non-JSON footer string plus implicit assertion.
    var footer9 = _sb("arbitrary-string-that-isn't-json")
    var implicit9 = _sb("{\"test-vector\":\"4-E-9\"}")
    var tok9 = paseto_v4_local_seal(key, hidden_pt, footer9, implicit9, nonce_a)
    assert_equal(
        tok9,
        "v4.local.32VIErrEkmY4JVILovbmfPXKW9wT1OdQepjMTC_MOtjA4kiqw7_tcaOM5GNEcnTxl60WiA8rd3wgFSNb_UdJPXjpzm0KW9ojM5f4O2mRvE2IcweP-PRdoHjd5-RHCiExR1IK6t6tybdlmnMwcDMw0YxA_gFSE_IUWl78aMtOepFYSWYfQA.YXJiaXRyYXJ5LXN0cmluZy10aGF0LWlzbid0LWpzb24",
    )
    var open9 = paseto_v4_local_open_ex(key, tok9, implicit9)
    assert_true(open9.ok)
    assert_equal(_str_of(open9.message), _str_of(hidden_pt))

    # 4-F-4: last tag character altered (expect-fail).
    assert_false(
        paseto_v4_local_open_ex(
            key,
            "v4.local.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAr68PS4AXe7If_ZgesdkUMvSwscFlAl1pk5HC0e8kApeaqMfGo_7OpBnwJOAbY9V7WU6abu74MmcUE8YWAiaArVI8XJ5hOb_4v9RmDkneN0S92dx0OW4pgy7omxgf3S8c3LlQh",
            _sb(""),
        ).ok
    )
    # 4-F-5: padded Base64URL payload (expect-fail).
    assert_false(
        paseto_v4_local_open_ex(
            key,
            "v4.local.32VIErrEkmY4JVILovbmfPXKW9wT1OdQepjMTC_MOtjA4kiqw7_tcaOM5GNEcnTxl60WkwMsYXw6FSNb_UdJPXjpzm0KW9ojM5f4O2mRvE2IcweP-PRdoHjd5-RHCiExR1IK6t4x-RMNXtQNbz7FvFZ_G-lFpk5RG3EOrwDL6CgDqcerSQ==.eyJraWQiOiJ6VmhNaVBCUDlmUmYyc25FY1Q3Z0ZUaW9lQTlDT2NOeTlEZmdMMVc2MGhhTiJ9",
            _sb(""),
        ).ok
    )

    # Empty plaintext: decoded payload is exactly the 64-byte floor.
    var tok_empty = paseto_v4_local_seal(key, _sb(""), _sb(""), _sb(""), nonce_a)
    var open_empty = paseto_v4_local_open_ex(key, tok_empty, _sb(""))
    assert_true(open_empty.ok)
    assert_equal(len(open_empty.message), 0)

    # Wrong key fails the MAC check.
    var wrong_key = _seq(0x71, 32)
    assert_false(paseto_v4_local_open_ex(wrong_key, tok1, _sb("")).ok)
    # Short key / nonce seal to the empty string.
    assert_equal(paseto_v4_local_seal(_sb("short"), secret_pt, _sb(""), _sb(""), nonce_a), "")
    assert_equal(paseto_v4_local_seal(key, secret_pt, _sb(""), _sb(""), _sb("short")), "")


# ----------------------------------------------------------------------
# PASETO v4.public vectors (4-S-1/2/3) + tampering
# ----------------------------------------------------------------------


def test_paseto_public_vectors() raises:
    var seed = _hb("b4cbfb43df4ce210727d953e4a713307fa19bb7d9f85041438d9e11b942a3774")
    assert_equal(len(seed), 32)
    var pub = _hb("1eb9dbbbbc047c03fd70604e0071f0987e16b28b757225c11f00415d0e20b1a2")
    var kid_footer = _sb("{\"kid\":\"zVhMiPBP9fRf2snEcT7gFTioeA9COcNy9DfgL1W60haN\"}")
    var msg = _sb("{\"data\":\"this is a signed message\",\"exp\":\"2022-01-01T00:00:00+00:00\"}")
    assert_equal(_hex(ed25519_public_key(seed)), _hex(pub))

    # 4-S-1: bare signature.
    var tok1 = paseto_v4_public_sign(seed, msg, _sb(""), _sb(""))
    assert_equal(
        tok1,
        "v4.public.eyJkYXRhIjoidGhpcyBpcyBhIHNpZ25lZCBtZXNzYWdlIiwiZXhwIjoiMjAyMi0wMS0wMVQwMDowMDowMCswMDowMCJ9bg_XBBzds8lTZShVlwwKSgeKpLT3yukTw6JUz3W4h_ExsQV-P0V54zemZDcAxFaSeef1QlXEFtkqxT1ciiQEDA",
    )
    var open1 = paseto_v4_public_open_ex(pub, tok1, _sb(""))
    assert_true(open1.ok)
    assert_equal(_str_of(open1.message), _str_of(msg))

    # 4-S-2: kid footer.
    var tok2 = paseto_v4_public_sign(seed, msg, kid_footer, _sb(""))
    assert_equal(
        tok2,
        "v4.public.eyJkYXRhIjoidGhpcyBpcyBhIHNpZ25lZCBtZXNzYWdlIiwiZXhwIjoiMjAyMi0wMS0wMVQwMDowMDowMCswMDowMCJ9v3Jt8mx_TdM2ceTGoqwrh4yDFn0XsHvvV_D0DtwQxVrJEBMl0F2caAdgnpKlt4p7xBnx1HcO-SPo8FPp214HDw.eyJraWQiOiJ6VmhNaVBCUDlmUmYyc25FY1Q3Z0ZUaW9lQTlDT2NOeTlEZmdMMVc2MGhhTiJ9",
    )
    var open2 = paseto_v4_public_open_ex(pub, tok2, _sb(""))
    assert_true(open2.ok)
    assert_equal(_str_of(open2.message), _str_of(msg))

    # 4-S-3: footer plus implicit assertion.
    var implicit3 = _sb("{\"test-vector\":\"4-S-3\"}")
    var tok3 = paseto_v4_public_sign(seed, msg, kid_footer, implicit3)
    assert_equal(
        tok3,
        "v4.public.eyJkYXRhIjoidGhpcyBpcyBhIHNpZ25lZCBtZXNzYWdlIiwiZXhwIjoiMjAyMi0wMS0wMVQwMDowMDowMCswMDowMCJ9NPWciuD3d0o5eXJXG5pJy-DiVEoyPYWs1YSTwWHNJq6DZD3je5gf-0M4JR9ipdUSJbIovzmBECeaWmaqcaP0DQ.eyJraWQiOiJ6VmhNaVBCUDlmUmYyc25FY1Q3Z0ZUaW9lQTlDT2NOeTlEZmdMMVc2MGhhTiJ9",
    )
    var open3 = paseto_v4_public_open_ex(pub, tok3, implicit3)
    assert_true(open3.ok)
    assert_equal(_str_of(open3.message), _str_of(msg))
    assert_false(paseto_v4_public_open_ex(pub, tok3, _sb("")).ok)

    # Empty message: payload is exactly the 64-byte signature floor.
    var tok_empty = paseto_v4_public_sign(seed, _sb(""), _sb(""), _sb(""))
    var open_empty = paseto_v4_public_open_ex(pub, tok_empty, _sb(""))
    assert_true(open_empty.ok)
    assert_equal(len(open_empty.message), 0)

    # Wrong public key.
    var wrong_pub = _hb("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
    assert_false(paseto_v4_public_open_ex(wrong_pub, tok1, _sb("")).ok)


def test_paseto_tampering() raises:
    var key = _seq(0x70, 32)
    var nonce = _hb("df654812bac492663825520ba2f6e67cf5ca5bdc13d4e7507a98cc4c2fcc3ad8")
    var footer = _sb("{\"kid\":\"abc123\"}")
    var implicit = _sb("purpose:access")
    var token = paseto_v4_local_seal(
        key, _sb("attack at dawn - tamper me not"), footer, implicit, nonce
    )
    assert_true(paseto_v4_local_open_ex(key, token, implicit).ok)

    var dots = _dot_positions(token)
    assert_equal(len(dots), 3)
    # One flipped character inside the ciphertext region.
    assert_false(paseto_v4_local_open_ex(key, _tamper_char(token, 20), implicit).ok)
    # One flipped character in the tag tail of the payload segment.
    assert_false(
        paseto_v4_local_open_ex(key, _tamper_char(token, dots[2] - 1), implicit).ok
    )
    # One flipped character in the footer segment (footer is in PAE).
    assert_false(
        paseto_v4_local_open_ex(key, _tamper_char(token, dots[2] + 2), implicit).ok
    )
    # Wrong implicit assertion.
    assert_false(paseto_v4_local_open_ex(key, token, _sb("purpose:refresh")).ok)
    assert_false(paseto_v4_local_open_ex(key, token, _sb("")).ok)
    # Non-zero pad bit in the last payload character.
    assert_false(paseto_v4_local_open_ex(key, _flip_pad_bit(token), implicit).ok)
    # Extra segment and trailing dot are rejected.
    assert_false(paseto_v4_local_open_ex(key, token + ".AAAA", implicit).ok)
    assert_false(paseto_v4_local_open_ex(key, token + ".", implicit).ok)
    # Decoded payload below the 64-byte floor, both schemes.
    assert_false(paseto_v4_local_open_ex(key, "v4.local.AAAA", _sb("")).ok)
    var pub = _hb("1eb9dbbbbc047c03fd70604e0071f0987e16b28b757225c11f00415d0e20b1a2")
    assert_false(paseto_v4_public_open_ex(pub, "v4.public.AAAA", _sb("")).ok)
    # Oversized token (over 4096 bytes) is rejected before decoding.
    var big = String("v4.local.")
    for _ in range(4100):
        big += "A"
    assert_false(paseto_v4_local_open_ex(key, big, _sb("")).ok)

    # Prefix confusion in both directions.
    assert_false(paseto_v4_public_open_ex(pub, token, implicit).ok)
    var seed = _hb("b4cbfb43df4ce210727d953e4a713307fa19bb7d9f85041438d9e11b942a3774")
    var pub_token = paseto_v4_public_sign(seed, _sb("hello"), footer, implicit)
    assert_true(paseto_v4_public_open_ex(pub, pub_token, implicit).ok)
    assert_false(paseto_v4_local_open_ex(key, pub_token, implicit).ok)

    # v4.public tampering: message flip, signature flip, wrong implicit.
    var pub_dots = _dot_positions(pub_token)
    assert_false(
        paseto_v4_public_open_ex(pub, _tamper_char(pub_token, 15), implicit).ok
    )
    assert_false(
        paseto_v4_public_open_ex(
            pub, _tamper_char(pub_token, pub_dots[2] - 1), implicit
        ).ok
    )
    assert_false(paseto_v4_public_open_ex(pub, pub_token, _sb("purpose:refresh")).ok)
    assert_false(
        paseto_v4_public_open_ex(pub, _tamper_char(pub_token, pub_dots[2] + 2), implicit).ok
    )


def main() raises:
    test_blake2b()
    test_sha2_and_hmac()
    test_xchacha20()
    test_ed25519_vectors()
    test_b64url_strict()
    test_paseto_local_vectors()
    test_paseto_public_vectors()
    test_paseto_tampering()
    print("auth paseto crypto tests passed")
