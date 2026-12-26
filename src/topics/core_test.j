# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.29.0

# abif - white-box tests for the core topic, and the builder of synthetic
# ABIF files the other overlays use. Spliced into abif_test.j via include.

/**
 * A tag for `build`.
 *
 * @field name {string} the tag name
 * @field number {int} the tag number
 * @field elementType {int} the element type
 * @field elementSize {int} bytes per element
 * @field data {bytes} the data; the count is its length over the element size
 */
def struct TestTag {
    name as string,
    number as int,
    elementType as int,
    elementSize as int,
    data as bytes
};

/**
 * Mark a call that should have thrown.
 *
 * @param what {string} what got through
 * @throws {Error} always, kind "missed"
 */
func missed(what as string) {
    throw Error{kind: "missed", message: $what};
}

/**
 * Write a big-endian integer into bytes.
 *
 * @param b {bytes} the bytes
 * @param at {int} where
 * @param value {int} the value; a negative one in two's complement
 * @param size {int} 1, 2 or 4 bytes
 * @return {bytes} the changed bytes
 */
func put(b as bytes, at as int, value as int, size as int) {
    def v as int init $value;
    if ($v < 0) {
        $v = $v + (1 << (8 * $size));
    }
    for (def i in 0..$size) {
        $b[$at + $i] = ($v >> (8 * ($size - 1 - $i))) & 255;
    }
    return $b;
}

/**
 * Integers as big-endian elements.
 *
 * @param values {list of int} the values
 * @param size {int} bytes each
 * @return {bytes} the data
 */
func packed(values as list of int, size as int) {
    def b as bytes init binary.make(len($values) * $size);
    for (def i in 0..len($values)) {
        $b = put($b, $i * $size, $values[$i], $size);
    }
    return $b;
}

/**
 * Bytes from a list of byte values.
 *
 * @param values {list of int} 0 to 255 each
 * @return {bytes} the bytes
 */
func bytesOf(values as list of int) {
    return packed($values, 1);
}

/**
 * Text as bytes.
 *
 * @param s {string} the text
 * @return {bytes} its UTF-8
 */
func utf(s as string) {
    return encoding.encode("utf-8", $s);
}

/**
 * A pString: a length byte, then the text.
 *
 * @param s {string} the text, under 256 bytes
 * @return {bytes} the data
 */
func pstr(s as string) {
    return binary.concat(bytesOf([len(utf($s))]), utf($s));
}

/**
 * A cString: the text, then a NUL.
 *
 * @param s {string} the text
 * @return {bytes} the data
 */
func cstr(s as string) {
    return binary.concat(utf($s), binary.make(1));
}

/**
 * A tag of shorts (type 4).
 *
 * @param name {string} the tag name
 * @param number {int} the tag number
 * @param values {list of int} the values
 * @return {TestTag} the tag
 */
func shortTag(name as string, number as int, values as list of int) {
    return TestTag{
        name: $name,
        number: $number,
        elementType: 4,
        elementSize: 2,
        data: packed($values, 2)
    };
}

/**
 * A pString tag (type 18).
 *
 * @param name {string} the tag name
 * @param number {int} the tag number
 * @param s {string} the text
 * @return {TestTag} the tag
 */
func pTag(name as string, number as int, s as string) {
    return TestTag{name: $name, number: $number, elementType: 18, elementSize: 1, data: pstr($s)};
}

/**
 * An ABIF file: the header, the data of every tag over 4 bytes from byte
 * 128 on, then the directory. Data of 4 bytes or less goes into its entry.
 *
 * @param version {int} the version, such as 101
 * @param tags {list of TestTag} the tags
 * @return {bytes} the file
 */
func build(version as int, tags as list of TestTag) {
    def parts as list of bytes init [binary.make(128)];
    def offsets as list of int init [];
    def at as int init 128;
    for (def t in $tags) {
        $offsets[] = $at;
        if (len($t.data) > 4) {
            $parts[] = $t.data;
            $at = $at + len($t.data);
        }
    }
    def dir as bytes init binary.make(28 * len($tags));
    for (def i in 0..len($tags)) {
        def t as TestTag init $tags[$i];
        def e as int init 28 * $i;
        for (def k in 0..4) {
            $dir[$e + $k] = utf($t.name)[$k];
        }
        $dir = put($dir, $e + 4, $t.number, 4);
        $dir = put($dir, $e + 8, $t.elementType, 2);
        $dir = put($dir, $e + 10, $t.elementSize, 2);
        $dir = put($dir, $e + 12, len($t.data) // $t.elementSize, 4);
        $dir = put($dir, $e + 16, len($t.data), 4);
        if (len($t.data) > 4) {
            $dir = put($dir, $e + 20, $offsets[$i], 4);
        } else {
            for (def k in 0..len($t.data)) {
                $dir[$e + 20 + $k] = $t.data[$k];
            }
        }
    }
    $parts[] = $dir;
    def b as bytes init binary.join($parts);
    for (def k in 0..4) {
        $b[$k] = utf("ABIF")[$k];
    }
    $b = put($b, 4, $version, 2);
    for (def k in 0..4) {
        $b[6 + $k] = utf("tdir")[$k];
    }
    $b = put($b, 10, 1, 4);
    $b = put($b, 14, 1023, 2);
    $b = put($b, 16, 28, 2);
    $b = put($b, 18, len($tags), 4);
    $b = put($b, 22, 28 * len($tags), 4);
    $b = put($b, 26, $at, 4);
    return $b;
}

/**
 * Where a built file's directory starts.
 *
 * @param b {bytes} the file
 * @return {int} the directory's offset
 */
func dirOf(b as bytes) {
    return binary.readInt("be", $b, 26, 4);
}

/**
 * A small sequencing file: two traces, a sample name and a short directory.
 *
 * @return {bytes} the file
 */
func sampleFile() {
    return build(
        101,
        [shortTag("DATA", 1, [1, -2, 300]), pTag("SMPL", 1, "S1"), shortTag("DATA", 9, [5, 6, 7])]);
}

/**
 * Assert that parsing throws an abif error with a message.
 *
 * @param b {bytes} the file
 * @param want {string} part of the message
 */
func refused(b as bytes, want as string) {
    try {
        parse($b);
        missed($want);
    } catch (e) {
        testing.assertEqual($e.kind, "abif");
        testing.assertContains($e.message, $want);
    }
}

func testParseReadsTheDirectory() {
    def f as File init parse(sampleFile());
    testing.assertEqual($f.version, 101);
    testing.assertEqual(tags($f), ["DATA1", "SMPL1", "DATA9"]);
    testing.assertTrue(has($f, "SMPL", 1));
    testing.assertFalse(has($f, "SMPL", 2));
    def e as Entry init entry($f, "DATA", 1);
    testing.assertEqual($e.elementType, 4);
    testing.assertEqual($e.elementSize, 2);
    testing.assertEqual($e.count, 3);
    testing.assertEqual($e.dataSize, 6);
    testing.assertEqual($e.offset, 128);
    def s as Entry init entry($f, "SMPL", 1);
    testing.assertEqual($s.offset, dirOf(sampleFile()) + 28 + 20);
    testing.assertEqual(raw($f, "SMPL", 1), pstr("S1"));
    testing.assertEqual(raw($f, "DATA", 9), packed([5, 6, 7], 2));
}

func testAnEmptyDirectoryAndAnEmptyTag() {
    def f as File init parse(build(101, []));
    testing.assertEqual(len(entries($f)), 0);
    $f = parse(build(300, [shortTag("OvrI", 11, [])]));
    testing.assertEqual($f.version, 300);
    testing.assertEqual(entry($f, "OvrI", 11).count, 0);
    testing.assertEqual(len(raw($f, "OvrI", 11)), 0);
}

func testWhatIsNoAbifFile() {
    refused(binary.make(127), "127 bytes, the header alone is 128");
    def b as bytes init sampleFile();
    $b[0] = 97;
    refused($b, "does not start with \"ABIF\"");
    refused(put(sampleFile(), 4, 99, 2), "ABIF version 99");
    refused(put(sampleFile(), 4, 400, 2), "ABIF version 400");
}

func testTheDirectoryIsChecked() {
    def b as bytes init sampleFile();
    $b[6] = 120;
    refused($b, "the header's directory entry is malformed");
    $b[6] = 255;
    refused($b, "the header's directory entry is malformed");
    refused(put(sampleFile(), 16, 27, 2), "the header's directory entry is malformed");
    refused(put(sampleFile(), 18, 4, 4), "the header's directory entry is malformed");
    try {
        parse(put(put(sampleFile(), 18, MAX_ENTRIES + 1, 4), 22, 28 * (MAX_ENTRIES + 1), 4));
        missed("too many entries");
    } catch (e) {
        testing.assertEqual($e.kind, "limit");
        testing.assertEqual($e.message, "65537 directory entries, more than 65536");
    }
    refused(
        put(put(sampleFile(), 18, 4, 4), 22, 112, 4),
        "the directory runs past the end of the file");
    refused(put(sampleFile(), 26, 100, 4), "the directory overlaps the header");
}

func testEachEntryIsChecked() {
    def d as int init dirOf(sampleFile());
    def b as bytes init sampleFile();
    $b[$d + 1] = 9;
    refused($b, "has a tag name that is not printable ASCII");
    refused(
        put(sampleFile(), $d + 4, -1, 4),
        "DATA -1: a negative number, or a type or element size below 1");
    refused(put(sampleFile(), $d + 10, 3, 2), "DATA 1: element type 4 has 2-byte elements, not 3");
    refused(put(sampleFile(), $d + 16, 8, 4), "DATA 1: 8 bytes of data for 3 elements of 2 bytes");
    refused(put(sampleFile(), $d + 20, 100, 4), "DATA 1: its 6 bytes at 100 lie outside the file");
    refused(put(sampleFile(), $d + 20, $d + 80, 4), "lie outside the file");
    def twice as bytes init build(101, [shortTag("DATA", 1, [1]), shortTag("DATA", 1, [2])]);
    refused($twice, "DATA 1 appears twice in the directory");
}

func testEntryNamesWhatIsMissing() {
    def f as File init parse(sampleFile());
    for (def bad in ["PBAS", "DAT"]) {
        try {
            entry($f, $bad, 1);
            missed($bad);
        } catch (e) {
            testing.assertEqual($e.kind, "abif");
        }
    }
    try {
        raw($f, "PBAS", 2);
        missed("PBAS 2");
    } catch (e) {
        testing.assertEqual($e.message, "the file has no PBAS 2");
    }
    try {
        entry($f, "DAT", 1);
        missed("DAT");
    } catch (e) {
        testing.assertEqual($e.message, "a tag name is four characters, got 3");
    }
}

func testOpenReadsAFile() {
    def dir as string init fs.makeTempDir("", "abif-test-");
    defer fs.removeAll($dir);
    fs.writeBytes($dir + "/a.ab1", sampleFile());
    testing.assertEqual(tags(open($dir + "/a.ab1")), ["DATA1", "SMPL1", "DATA9"]);
}

func testTheHeadersDirectoryEntryIsChecked() {
    refused(put(sampleFile(), 10, 2, 4), "the header's directory entry is malformed");
    refused(put(sampleFile(), 14, 1022, 2), "the header's directory entry is malformed");
}

func testLookupsTakeFourCharacterNames() {
    def tags as list of TestTag init [];
    for (def n in [1, 10]) {
        $tags[] = shortTag("DATA", $n, [$n]);
    }
    $tags[] = shortTag("ZERO", 0, [7]);
    def f as File init parse(build(101, $tags));
    testing.assertFalse(has($f, "DATA1", 0));
    testing.assertTrue(has($f, "DATA", 10));
    try {
        entry($f, "DATA1", 0);
        missed("DATA1 0");
    } catch (e) {
        testing.assertEqual($e.message, "a tag name is four characters, got 5");
    }
    testing.assertEqual(entry($f, "ZERO", 0).count, 1);
}

/**
 * A file parsed leniently.
 *
 * @param b {bytes} the file
 * @return {File} the file
 */
func lenient(b as bytes) {
    return parseWith($b, ParseOptions{lenient: true});
}

/**
 * Assert that even a lenient parse refuses bytes, with an abif error naming `want`.
 *
 * @param b {bytes} the file
 * @param want {string} part of the message
 */
func refusedLeniently(b as bytes, want as string) {
    try {
        lenient($b);
        missed($want);
    } catch (e) {
        testing.assertEqual($e.kind, "abif");
        testing.assertContains($e.message, $want);
    }
}

/**
 * The file of the lenient tests: a regular DATA 1, a PLst 5 whose element
 * size is 0 (as in GeneScan projects) and a NAME 1 of 0 elements holding 10
 * bytes (as in 310 sample sheets).
 *
 * @return {bytes} the file
 */
func bentFile() {
    def b as bytes init build(
        101,
        [
            shortTag("DATA", 1, [1, 2, 3]),
            pTag("PLst", 5, "abc"),
            TestTag{
                name: "NAME",
                number: 1,
                elementType: 2,
                elementSize: 1,
                data: utf("sheet name")
            }
        ]);
    def d as int init dirOf($b);
    $b = put($b, $d + 28 + 10, 0, 2);
    return put($b, $d + 56 + 12, 0, 4);
}

func testAStrictParseRefusesWhatALenientOneLists() {
    refused(bentFile(), "PLst 5: a negative number, or a type or element size below 1");
    def f as File init lenient(bentFile());
    testing.assertEqual(
        $f.issues,
        [
            "PLst 5: a negative number, or a type or element size below 1",
            "PLst 5: element type 18 has 1-byte elements, not 0",
            "PLst 5: 4 bytes of data for 4 elements of 0 bytes",
            "NAME 1: 10 bytes of data for 0 elements of 1 bytes"
        ]);
    testing.assertEqual(tags($f), ["DATA1", "PLst5", "NAME1"]);
    testing.assertEqual(parse(sampleFile()).issues, []);
    testing.assertEqual(lenient(sampleFile()).issues, []);
}

func testIrregularEntriesAreReadAsBytesOrText() {
    def f as File init lenient(bentFile());
    testing.assertEqual(ints($f, "DATA", 1), [1, 2, 3]);
    testing.assertEqual(raw($f, "NAME", 1), utf("sheet name"));
    testing.assertEqual(text($f, "NAME", 1), "sheet name");
    testing.assertEqual(text($f, "PLst", 5), "abc");
    testing.assertThrowsArgs("ints", [$f, "NAME", 1], "abif");
    def nameValue as Value init tag($f, "NAME", 1);
    match ($nameValue) {
        when Raw(r) { testing.assertEqual($r.data, utf("sheet name")); }
        else { missed("an irregular char tag decoded as values"); }
    }
}

func testALenientParseKeepsTheFirstOfARepeatedTag() {
    def f as File init lenient(build(101, [shortTag("DATA", 1, [1]), shortTag("DATA", 1, [2])]));
    testing.assertEqual($f.issues, ["DATA 1 appears twice in the directory; the first is used"]);
    testing.assertEqual(ints($f, "DATA", 1), [1]);
    testing.assertEqual(len(entries($f)), 1);
}

func testALenientParseStillRefusesWhatItCannotRead() {
    def d as int init dirOf(sampleFile());
    refusedLeniently(binary.make(10), "not an ABIF file");
    refusedLeniently(put(sampleFile(), $d + 4, -1, 4), "DATA -1: a negative number");
    refusedLeniently(put(sampleFile(), $d + 16, -1, 4), "DATA 1: a negative data size");
    refusedLeniently(
        put(sampleFile(), $d + 16, 600, 4),
        "DATA 1: its 600 bytes at 128 lie outside the file");
    def b as bytes init sampleFile();
    $b[$d + 1] = 9;
    refusedLeniently($b, "has a tag name that is not printable ASCII");
}

func testOpenWithReadsAFileLeniently() {
    def dir as string init fs.makeTempDir("", "abif-test-");
    defer fs.removeAll($dir);
    fs.writeBytes($dir + "/sheet", bentFile());
    testing.assertEqual(len(openWith($dir + "/sheet", ParseOptions{lenient: true}).issues), 4);
    testing.assertEqual(
        tags(openWith($dir + "/sheet", ParseOptions{lenient: true})),
        ["DATA1", "PLst5", "NAME1"]);
}

func testALenientParseReadsMacLettersInTagNames() {
    def b as bytes init build(101, [shortTag("SAPr", 1, [7])]);
    $b[dirOf($b) + 1] = 0x88;
    refused($b, "has a tag name that is not printable ASCII");
    def f as File init lenient($b);
    testing.assertEqual(tags($f), ["S\u0088Pr1"]);
    testing.assertEqual(ints($f, "S\u0088Pr", 1), [7]);
    testing.assertEqual(
        $f.issues,
        ["S\u0088Pr 1: a tag name that is not printable ASCII (read as ISO 8859-1)"]);
    $b[dirOf($b) + 1] = 0x7F;
    refusedLeniently($b, "has a tag name that is not printable ASCII");
}

func testTagsAfterARepeatedOneKeepTheirPlace() {
    def f as File init lenient(build(
        101,
        [
            shortTag("DATA", 1, [1]),
            shortTag("DATA", 1, [2]),
            shortTag("DATA", 2, [3]),
            pTag("SMPL", 1, "x")
        ]));
    testing.assertEqual(tags($f), ["DATA1", "DATA2", "SMPL1"]);
    testing.assertEqual(ints($f, "DATA", 2), [3]);
    testing.assertEqual(text($f, "SMPL", 1), "x");
}
