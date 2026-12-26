# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.29.0

# abif - core: the header, the directory and its checks, and finding an
# entry. Spliced into abif.j via include.

/** The most directory entries a file may have; real files have 20 to 200. */
export def const MAX_ENTRIES as int init 65536;

# the header: "ABIF", the version, the directory's own entry, reserved space
def const HEADER_SIZE as int init 128;

# one directory entry
def const ENTRY_SIZE as int init 28;

# the element size each defined type must declare; other types are not checked
def const ELEMENT_SIZES as map of int to int init {
    1: 1,
    2: 1,
    3: 2,
    4: 2,
    5: 4,
    7: 4,
    8: 8,
    10: 4,
    11: 4,
    12: 10,
    13: 1,
    18: 1,
    19: 1
};

/**
 * One directory entry: where a tag's data is and how to read it.
 *
 * @field name {string} the tag name, four characters such as `DATA`
 * @field number {int} the tag number, 0 and up; 1 and up in real files (`DATA` 1 to 12, 105, ...)
 * @field elementType {int} the element type code (see `typeName`)
 * @field elementSize {int} bytes per element
 * @field count {int} the number of elements
 * @field dataSize {int} bytes of data, `count * elementSize`
 * @field offset {int} where the data starts in the file; data of 4 bytes or less sits in the entry
 *   itself
 */
export def struct Entry {
    name as string,
    number as int,
    elementType as int,
    elementSize as int,
    count as int,
    dataSize as int,
    offset as int
};

/**
 * A parsed ABIF file: its bytes and their checked directory. The directory
 * is kept as one list per `Entry` field, entry i at position i of each, so a
 * `File` holds none of the module's structs and passes into the module
 * without being rebuilt (a `list of Entry` would be rebuilt on every call: 63 MB
 * for one call per tag of an 800 KB file). `entries` and `entry` return
 * `Entry` structs.
 *
 * @field version {int} the format version: 101 in `.ab1` and `.fsa`, 300 in 3500 HID files
 * @field names {list of string} each entry's tag name, in file order
 * @field numbers {list of int} each entry's tag number
 * @field elementTypes {list of int} each entry's element type
 * @field elementSizes {list of int} each entry's element size
 * @field counts {list of int} each entry's element count
 * @field dataSizes {list of int} each entry's data size
 * @field offsets {list of int} each entry's data offset in the file
 * @field index {map of string to int} the position of each tag in those lists, keyed `NAME` +
 *   number (`DATA9`)
 * @field data {bytes} the whole file
 * @field issues {list of string} the rules a leniently parsed file breaks, one message per broken
 *   rule (`parseWith`); empty for a strictly parsed file
 */
export def struct File {
    version as int,
    names as list of string,
    numbers as list of int,
    elementTypes as list of int,
    elementSizes as list of int,
    counts as list of int,
    dataSizes as list of int,
    offsets as list of int,
    index as map of string to int,
    data as bytes,
    issues as list of string
};

/**
 * How `parseWith` reads a file.
 *
 * @field lenient {bool} accept entries that break the format's rules (an element type or size below
 *   1, an element size its type does not have, a data size that is not count x element size, a
 *   repeated tag, a tag name with bytes over 126) and list them in `File.issues` instead of
 *   refusing the file; GeneScan and Data Collection documents of the ABI PRISM 310 era and some
 *   1990s sample files need it
 */
export def struct ParseOptions {
    lenient as bool
};

/**
 * Throw an abif error.
 *
 * The message carries no `abif: ` prefix: the kind already says where the
 * error comes from.
 *
 * @param message {string} what went wrong
 * @throws {Error} kind "abif", always
 */
func fail(message as string) {
    throw Error{kind: "abif", message: $message};
}

/**
 * Parse an ABIF file. The header and every directory entry are checked
 * against the file first: the magic, the version, the directory's place,
 * each tag name, element sizes, counts and data ranges, and duplicate tags.
 *
 * @param data {bytes} the file
 * @return {File} the file with its directory
 * @throws {Error} kind "abif" when the bytes are no ABIF file or the directory does not fit them;
 *   kind "limit" for more than `MAX_ENTRIES` entries
 * @example
 *   def f as abif.File init abif.parse(fs.readBytes("run.fsa"));
 */
export func parse(data as bytes) as File {
    return parseWith($data, ParseOptions{lenient: false});
}

/**
 * Parse an ABIF file with options. A lenient parse still refuses what it
 * cannot read safely - a bad header, an unreadable tag name, a negative
 * number, data outside the file - but accepts entries that break the
 * format's other rules and lists each break in `File.issues`. The typed
 * readers refuse an irregular entry (its count, size and type disagree);
 * `raw` reads its bytes, `text` its text.
 *
 * @param data {bytes} the file
 * @param opts {ParseOptions} the options
 * @return {File} the file with its directory
 * @throws {Error} kind "abif" when the bytes are no ABIF file or the directory does not fit them;
 *   kind "limit" for more than `MAX_ENTRIES` entries
 * @example
 *   def f as abif.File init abif.parseWith(
 *       fs.readBytes("SS-280100"), abif.ParseOptions{lenient: true});
 *   for (def issue in $f.issues) {
 *       io.printf("%s\n", $issue);
 *   }
 */
export func parseWith(data as bytes, opts as ParseOptions) as File {
    if (len($data) < HEADER_SIZE) {
        fail(io.sprintf("not an ABIF file: %d bytes, the header alone is 128", len($data)));
    }
    if (not binary.startsWith($data, encoding.encode("utf-8", "ABIF"))) {
        fail("not an ABIF file: it does not start with \"ABIF\"");
    }
    def version as int init binary.readUint("be", $data, 4, 2);
    if ($version < 100 or $version >= 400) {
        fail(io.sprintf("ABIF version %d; this deck reads 1.xx to 3.xx", $version));
    }
    # the header's own entry for the directory; its data size is the space
    # reserved for it (3584 bytes for 113 entries in a 310 file), so only
    # the entries it counts are read
    def count as int init binary.readInt("be", $data, 18, 4);
    def reserved as int init binary.readInt("be", $data, 22, 4);
    def at as int init binary.readInt("be", $data, 26, 4);
    if (not binary.startsWith($data[6..10], encoding.encode("utf-8", "tdir")) or
        binary.readInt("be", $data, 10, 4) != 1 or binary.readInt("be", $data, 14, 2) != 1023 or
        binary.readInt("be", $data, 16, 2) != ENTRY_SIZE or $count < 0 or
        $reserved < $count * ENTRY_SIZE) {
        fail("the header's directory entry is malformed");
    }
    if ($count > MAX_ENTRIES) {
        throw Error{
            kind: "limit",
            message: io.sprintf("%d directory entries, more than %d", $count, MAX_ENTRIES)
        };
    }
    if ($count > 0 and $at < HEADER_SIZE) {
        fail("the directory overlaps the header");
    }
    def f as File init File{
        version: $version,
        names: [],
        numbers: [],
        elementTypes: [],
        elementSizes: [],
        counts: [],
        dataSizes: [],
        offsets: [],
        index: {},
        data: $data,
        issues: []
    };
    for (def i in 0..$count) {
        def e as Entry init readEntry($data, $at + $i * ENTRY_SIZE, len($data), $opts.lenient);
        def key as string init $e.name + convert.toString($e.number);
        if (maps.has($f.index, $key)) {
            def twice as string init io.sprintf(
                "%s %d appears twice in the directory",
                $e.name,
                $e.number);
            if (not $opts.lenient) {
                fail($twice);
            }
            # the first one stays reachable; the repeat is listed, not indexed
            $f.issues[] = $twice + "; the first is used";
            continue;
        }
        if ($opts.lenient) {
            for (def issue in ruleBreaks($e)) {
                $f.issues[] = $issue;
            }
        }
        # a repeated tag was left out: the position in the lists, not $i
        $f.index[$key] = len($f.names);
        $f.names[] = $e.name;
        $f.numbers[] = $e.number;
        $f.elementTypes[] = $e.elementType;
        $f.elementSizes[] = $e.elementSize;
        $f.counts[] = $e.count;
        $f.dataSizes[] = $e.dataSize;
        $f.offsets[] = $e.offset;
    }
    return $f;
}

/**
 * Read and parse an ABIF file.
 *
 * @param path {string} the file, such as `sample.ab1`
 * @return {File} the file with its directory
 * @throws {Error} kind "abif" when the file is no ABIF file; reading it can throw as `fs.readBytes`
 *   does
 */
export func open(path as string) as File {
    return parse(fs.readBytes($path));
}

/**
 * Read and parse an ABIF file with options (see `parseWith`).
 *
 * @param path {string} the file
 * @param opts {ParseOptions} the options
 * @return {File} the file with its directory
 * @throws {Error} kind "abif" when the file is no ABIF file; reading it can throw as `fs.readBytes`
 *   does
 */
export func openWith(path as string, opts as ParseOptions) as File {
    return parseWith(fs.readBytes($path), $opts);
}

/**
 * Read and check the directory entry at `at`.
 *
 * @param data {bytes} the file
 * @param at {int} where the entry starts
 * @param size {int} the file's length
 * @param lenient {bool} let the rules of `ruleBreaks` pass
 * @return {Entry} the entry, `offset` made absolute for inline data
 */
func readEntry(data as bytes, at as int, size as int, lenient as bool) {
    if ($at + ENTRY_SIZE > $size) {
        fail("the directory runs past the end of the file");
    }
    # control characters never; bytes over 126 (Mac OS Roman letters in
    # 310-era injection lists: S\x88Pr) only leniently, read byte for byte as
    # ISO 8859-1 so every name stays distinct
    for (def i in 0..4) {
        def c as int init $data[$at + $i];
        if ($c < 32 or $c == 127 or ($c > 126 and not $lenient)) {
            fail(io.sprintf(
                "the directory entry at byte %d has a tag name that is not printable ASCII",
                $at));
        }
    }
    def e as Entry init Entry{
        name: encoding.decode("iso-8859-1", $data[$at..$at + 4]),
        number: binary.readInt("be", $data, $at + 4, 4),
        elementType: binary.readInt("be", $data, $at + 8, 2),
        elementSize: binary.readInt("be", $data, $at + 10, 2),
        count: binary.readInt("be", $data, $at + 12, 4),
        dataSize: binary.readInt("be", $data, $at + 16, 4),
        offset: binary.readInt("be", $data, $at + 20, 4)
    };
    def what as string init io.sprintf("%s %d", $e.name, $e.number);
    def typeOrSize as bool init $e.elementType < 1 or $e.elementSize < 1;
    if ($e.number < 0 or $e.count < 0 or ($typeOrSize and not $lenient)) {
        fail($what + ": a negative number, or a type or element size below 1");
    }
    # strictly, a negative size fails the size rule below, with its message
    if ($lenient and $e.dataSize < 0) {
        fail($what + ": a negative data size");
    }
    if (not $lenient) {
        def breaks as list of string init ruleBreaks($e);
        if (len($breaks) > 0) {
            fail($breaks[0]);
        }
    }
    if ($e.dataSize <= 4) {
        $e.offset = $at + 20;
    } elseif ($e.offset < HEADER_SIZE or $e.offset > $size - $e.dataSize) {
        fail(io.sprintf(
            "%s: its %d bytes at %d lie outside the file",
            $what,
            $e.dataSize,
            $e.offset));
    }
    return $e;
}

/**
 * The format rules an entry breaks, in the order a strict parse checks them.
 *
 * @param e {Entry} the entry
 * @return {list of string} one message per broken rule, empty for a regular entry
 */
func ruleBreaks(e as Entry) {
    def what as string init io.sprintf("%s %d", $e.name, $e.number);
    def out as list of string init [];
    for (def i in 0..len($e.name)) {
        if (convert.toCodepoint($e.name[$i..$i + 1]) > 126) {
            $out[] = $what + ": a tag name that is not printable ASCII (read as ISO 8859-1)";
            break;
        }
    }
    for (def b in structureBreaks($e)) {
        $out[] = $b;
    }
    return $out;
}

/**
 * The rules on an entry's shape it breaks: what makes its elements unsafe
 * to read (its name does not matter here).
 *
 * @param e {Entry} the entry
 * @return {list of string} one message per broken rule
 */
func structureBreaks(e as Entry) {
    def what as string init io.sprintf("%s %d", $e.name, $e.number);
    def out as list of string init [];
    if ($e.elementType < 1 or $e.elementSize < 1) {
        $out[] = $what + ": a negative number, or a type or element size below 1";
    }
    if (maps.has(ELEMENT_SIZES, $e.elementType) and
        $e.elementSize != ELEMENT_SIZES[$e.elementType]) {
        $out[] = io.sprintf(
            "%s: element type %d has %d-byte elements, not %d",
            $what,
            $e.elementType,
            ELEMENT_SIZES[$e.elementType],
            $e.elementSize);
    }
    if ($e.dataSize != $e.count * $e.elementSize) {
        $out[] = io.sprintf(
            "%s: %d bytes of data for %d elements of %d bytes",
            $what,
            $e.dataSize,
            $e.count,
            $e.elementSize);
    }
    return $out;
}

/**
 * Whether an entry keeps the format's rules: what every entry of a strictly
 * parsed file does. Only a lenient parse admits irregular ones.
 *
 * @param e {Entry} the entry
 * @return {bool} true for a regular entry
 */
func regular(e as Entry) {
    return len(structureBreaks($e)) == 0;
}

/**
 * Every tag in the file, as `NAME` + number (`DATA9`, `PBAS2`), in file
 * order.
 *
 * @param f {File} the file
 * @return {list of string} the tags
 */
export func tags(f as File) as list of string {
    def out as list of string init [];
    for (def i in 0..len($f.names)) {
        $out[] = $f.names[$i] + convert.toString($f.numbers[$i]);
    }
    return $out;
}

/**
 * The directory, in file order.
 *
 * @param f {File} the file
 * @return {list of Entry} every entry
 * @example
 *   for (def e in abif.entries($f)) {
 *       io.printf("%s %d: %s\n", $e.name, $e.number, abif.typeName($e.elementType));
 *   }
 */
export func entries(f as File) as list of Entry {
    def out as list of Entry init [];
    for (def i in 0..len($f.names)) {
        $out[] = entryAt($f, $i);
    }
    return $out;
}

/**
 * The entry at a position of the directory.
 *
 * @param f {File} the file
 * @param i {int} the position
 * @return {Entry} the entry
 */
func entryAt(f as File, i as int) {
    return Entry{
        name: $f.names[$i],
        number: $f.numbers[$i],
        elementType: $f.elementTypes[$i],
        elementSize: $f.elementSizes[$i],
        count: $f.counts[$i],
        dataSize: $f.dataSizes[$i],
        offset: $f.offsets[$i]
    };
}

/**
 * Whether the file has a tag.
 *
 * @param f {File} the file
 * @param name {string} the tag name, such as `PBAS`
 * @param number {int} the tag number
 * @return {bool} true when the directory lists it; false for a name that is not four characters
 */
export func has(f as File, name as string, number as int) as bool {
    return len($name) == 4 and maps.has($f.index, $name + convert.toString($number));
}

/**
 * The directory entry of a tag.
 *
 * @param f {File} the file
 * @param name {string} the tag name, such as `DATA`
 * @param number {int} the tag number
 * @return {Entry} its entry
 * @throws {Error} kind "abif" when the name is not four characters or the file has no such tag
 */
export func entry(f as File, name as string, number as int) as Entry {
    # names are four characters, so `NAME` + number is a unique key only
    # for a four-character name: ("DATA1", 0) would find DATA 10
    if (len($name) != 4) {
        fail(io.sprintf("a tag name is four characters, got %d", len($name)));
    }
    def key as string init $name + convert.toString($number);
    if (not maps.has($f.index, $key)) {
        fail(io.sprintf("the file has no %s %d", $name, $number));
    }
    return entryAt($f, $f.index[$key]);
}

/**
 * The bytes of a tag's data, whatever its type.
 *
 * @param f {File} the file
 * @param name {string} the tag name
 * @param number {int} the tag number
 * @return {bytes} the data, `dataSize` bytes
 * @throws {Error} kind "abif" when the file has no such tag
 */
export func raw(f as File, name as string, number as int) as bytes {
    def e as Entry init entry($f, $name, $number);
    return $f.data[$e.offset..$e.offset + $e.dataSize];
}
