<?php
/**
 * Regenerates test/golden.txt — the answers PHP gives, which test/parity.zig
 * then holds this library to.
 *
 *     php tools/gen-golden.php > test/golden.txt
 *
 * Each line is "label<TAB>hex", the hex being the raw bytes of PHP's answer so
 * that NULs, invalid UTF-8 and trailing whitespace all survive the round trip.
 *
 * The labels here and the labels in test/parity.zig must match EXACTLY, in both
 * directions; the Zig side fails if either list has an entry the other lacks,
 * so a case cannot be quietly dropped from one side.
 */
error_reporting(E_ALL & ~E_DEPRECATED);
mb_internal_encoding('UTF-8');

$lines = [];
function out(string $label, string $value): void {
    global $lines;
    if (isset($lines[$label])) {
        fwrite(STDERR, "duplicate label: $label\n");
        exit(1);
    }
    $lines[$label] = bin2hex($value);
}
/** A position-or-false result, canonicalised. */
function posv(string $label, $v): void { out($label, $v === false ? 'FALSE' : (string)$v); }
/** A comparison, canonicalised to the words this library's Order uses. */
function ord3(string $label, int $v): void { out($label, $v < 0 ? 'lt' : ($v > 0 ? 'gt' : 'eq')); }
function b(string $label, bool $v): void { out($label, $v ? '1' : '0'); }
function n(string $label, $v): void { out($label, (string)$v); }

// ── case ────────────────────────────────────────────────────────────────────
out('strtoupper.ascii',      strtoupper('hello World 42'));
out('strtoupper.latin1',     strtoupper('Grüße'));
out('strtolower.mixed',      strtolower('HeLLo ÄBC'));
out('ucfirst.basic',         ucfirst('hello world'));
out('ucfirst.empty',         ucfirst(''));
out('lcfirst.basic',         lcfirst('HELLO'));
out('ucwords.default',       ucwords('hELLO wORLD'));
out('ucwords.delims',        ucwords('hello|world-again', '|-'));

// ── trim ────────────────────────────────────────────────────────────────────
out('trim.default',          trim(" \t\n\r\0\x0Babc\x0B\0\r\n\t "));
out('trim.formfeed',         trim("\x0Cabc\x0C"));
out('trim.range',            trim('xyzHelloxyz', 'x..z'));
out('ltrim.spaces',          ltrim('  abc  '));
out('rtrim.spaces',          rtrim('  abc  '));
out('trim.allgone',          trim('     '));

// ── search ──────────────────────────────────────────────────────────────────
posv('strpos.hit0',           strpos('abc', 'a'));
posv('strpos.miss',           strpos('abc', 'z'));
posv('strpos.empty',          strpos('abc', ''));
posv('strpos.offset',         strpos('abcabc', 'a', 1));
posv('strpos.negoffset',      strpos('abcabc', 'a', -3));
posv('stripos.basic',         stripos('ABCabc', 'bc'));
posv('strrpos.basic',         strrpos('abcabc', 'b'));
posv('strrpos.negneedlelong', strrpos('abcabc', 'bc', -1));
posv('strrpos.neg1',          strrpos('abcabc', 'b', -1));
posv('strrpos.neg3',          strrpos('abcabc', 'b', -3));
posv('strrpos.posoffset',     strrpos('abcabc', 'a', 1));
posv('strripos.basic',        strripos('abcAbc', 'AB'));
posv('strripos.offset',       strripos('abcAbc', 'a', 1));
out('strstr.after',          strstr('user@example.com', '@'));
out('strstr.before',         strstr('user@example.com', '@', true));
out('stristr.after',         stristr('abcBC', 'bc'));
out('strrchr.path',          strrchr('/a/b/file.txt', '/'));
out('strpbrk.basic',         strpbrk('This is a test', 'st'));
n('strspn.digits',           strspn('42 is the answer', '0123456789 '));
n('strcspn.basic',           strcspn('42 is', ' i'));
n('substr_count.overlap',    substr_count('aaa', 'aa'));
n('substr_count.basic',      substr_count('hello hello', 'hello'));
b('str_contains.empty',      str_contains('abc', ''));
b('str_starts_with.yes',     str_starts_with('abcdef', 'abc'));
b('str_ends_with.no',        str_ends_with('abcdef', 'abc'));

// ── substring ───────────────────────────────────────────────────────────────
out('substr.pos',            substr('abcdef', 2));
out('substr.neg',            substr('abcdef', -2));
out('substr.underflow',      substr('abcdef', -99));
out('substr.overflow',       substr('abcdef', 99));
out('substr.neglen',         substr('abcdef', 1, -2));
out('substr.neglen.empty',   substr('abc', 1, -5));
out('substr_replace.grow',   substr_replace('Hello world', 'brave new ', 6, 0));
out('substr_replace.cut',    substr_replace('Hello world', '', 5));
out('substr_replace.neg',    substr_replace('abcdef', 'X', -2));
ord3('substr_compare.eq',    substr_compare('Hello world', 'world', 6));
ord3('substr_compare.ci',    substr_compare('Hello WORLD', 'world', 6, null, true));
out('str_split.3',           implode('|', str_split('abcdefg', 3)));
n('str_split.empty',         count(str_split('', 3)));

// ── building ────────────────────────────────────────────────────────────────
out('str_pad.noop',          str_pad('abcdef', 3, ' '));
out('str_pad.left',          str_pad('5', 7, '-=', STR_PAD_LEFT));
out('str_pad.both',          str_pad('x', 6, 'ab', STR_PAD_BOTH));
out('str_pad.zero',          str_pad('42', 5, '0', STR_PAD_LEFT));
out('str_repeat.3',          str_repeat('ab', 3));
out('str_repeat.0',          str_repeat('ab', 0));
out('strrev.ascii',          strrev('Hello'));

// ── split / join ────────────────────────────────────────────────────────────
out('explode.empties',       implode('|', explode(',', 'a,,b,')));
n('explode.emptysubject',    count(explode(',', '')));
out('explode.limit2',        implode('|', explode(',', 'a,b,c,d', 2)));
out('explode.limit0',        implode('|', explode(',', 'a,b,c', 0)));
out('explode.limitneg',      implode('|', explode(',', 'a,b,c,d', -2)));
n('explode.limitnegall',     count(explode(',', 'a,b', -5)));
out('implode.basic',         implode('/', ['usr', 'local', 'bin']));
out('implode.empty',         implode(',', []));
out('str_getcsv.quoted',     implode('|', str_getcsv('a,"b,c","say ""hi""",', ',', '"', '')));

// ── replacement ─────────────────────────────────────────────────────────────
out('str_replace.basic',     str_replace('o', '0', 'foo boo'));
n('str_replace.count',       (function () { str_replace('o', '0', 'foo boo', $c); return $c; })());
out('str_replace.emptysearch', str_replace('', 'x', 'abc'));
out('str_ireplace.basic',    str_ireplace('WORLD', 'there', 'Hello World'));
out('str_replace.chained',   str_replace(['a', 'b'], ['b', 'c'], 'a'));
out('str_replace.shortrepl', str_replace(['x', 'y'], ['X'], 'xyz'));
out('strtr.bytemap',         strtr('hello', 'el', 'ip'));
out('strtr.shortto',         strtr('abc', 'abc', 'x'));
out('strtr.pairs.longest',   strtr('Hi all', ['Hi' => 'Hello', 'Hi all' => 'Hi everyone']));
out('strtr.pairs.norescan',  strtr('a', ['a' => 'b', 'b' => 'c']));
out('str_rot13.basic',       str_rot13('Hello, World! 42'));
out('str_increment.z',       str_increment('z'));
out('str_increment.Az',      str_increment('Az'));
out('str_increment.a9',      str_increment('a9'));
out('str_increment.Zz',      str_increment('Zz'));
out('str_decrement.aa',      str_decrement('aa'));
out('str_decrement.10',      str_decrement('10'));
out('str_decrement.b0',      str_decrement('b0'));

// ── wrapping ────────────────────────────────────────────────────────────────
out('wordwrap.basic',        wordwrap('The quick brown fox sat over the lazy dog', 15, "\n", false));
out('wordwrap.cut',          wordwrap('A very long woooooooooooord.', 8, "\n", true));
out('wordwrap.nocut',        wordwrap('A very long woooooooooooooooooord. and something', 8, "\n", false));
out('nl2br.xhtml',           nl2br("a\r\nb\nc\rd"));
out('nl2br.html',            nl2br("a\nb", false));
out('chunk_split.3',         chunk_split('abcdefg', 3, '-'));
n('str_word_count.default',  str_word_count("Hello fri3nd, you're looking          good today!"));
n('str_word_count.digits',   str_word_count("Hello fri3nd, you're looking          good today!", 0, '0..9'));
out('str_word_count.words',  implode('|', str_word_count("Hello fri3nd, you're", 1)));
out('count_chars.used',      count_chars('hello', 3));

// ── comparison ──────────────────────────────────────────────────────────────
ord3('strcmp.lt',            strcmp('abc', 'abd'));
ord3('strcmp.prefix',        strcmp('abc', 'abcd'));
ord3('strncmp.eq',           strncmp('abcdef', 'abcxyz', 3));
ord3('strcasecmp.eq',        strcasecmp('HeLLo', 'hello'));
ord3('strnatcmp.img',        strnatcmp('img10', 'img2'));
ord3('strnatcmp.img2',       strnatcmp('img2', 'img10'));
ord3('strcmp.img',           strcmp('img10', 'img2'));
ord3('strnatcasecmp.eq',     strnatcasecmp('IMG12', 'img12'));
n('levenshtein.kitten',      levenshtein('kitten', 'sitting'));
n('levenshtein.costs',       levenshtein('abcde', 'abc', 1, 1, 5));
n('similar_text.world',      similar_text('World', 'Word'));
n('similar_text.hello',      similar_text('Hello', 'World'));
n('similar_text.test',       similar_text('test', 'text'));
n('similar_text.phrase',     similar_text('PHP IS GREAT', 'WITH MYSQL'));
out('soundex.euler',         soundex('Euler'));
out('soundex.lukasiewicz',   soundex('Lukasiewicz'));
out('soundex.digits',        soundex('123'));
out('metaphone.thompson',    metaphone('Thompson'));
out('metaphone.php',         metaphone('php'));
out('metaphone.school',      metaphone('School'));
out('metaphone.wright',      metaphone('Wright'));
out('metaphone.knight',      metaphone('knight'));
out('metaphone.capped',      metaphone('Thompson', 2));

// ── numbers ─────────────────────────────────────────────────────────────────
out('number_format.2dp',     number_format(1234.5678, 2));
out('number_format.halfup',  number_format(2.5, 0));
out('number_format.negzero', number_format(-0.004, 2));
out('number_format.neg',     number_format(-1234.5678, 2));
// number_format rounds half AWAY from zero where sprintf rounds half to even,
// so the same midpoint gives different answers in the two. Both are PHP.
out('number_format.tie',     number_format(1.125, 2) . '|' . number_format(2.5, 0) . '|' . number_format(0.125, 2) . '|' . number_format(7.25, 1));
out('number_format.euro',    number_format(1234567.891, 2, ',', ' '));
out('number_format.negdp',   number_format(1234.5678, -2));
out('number_format.carry',   number_format(999.95, 1));
out('number_format.nosep',   number_format(1000, 0, '.', ''));

// ── escaping ────────────────────────────────────────────────────────────────
out('addslashes.all',        addslashes("O'\"\\\0"));
out('stripslashes.all',      stripslashes("O\\'\\\"\\\\\\0"));
out('stripslashes.trailing', stripslashes('a\\'));
out('addcslashes.ctrl',      addcslashes("foo[bar]\n\t\x01\xFF", "A..Z\n\t\x01\xFF"));
out('addcslashes.digits',    addcslashes('abc09', '0..9'));
out('addcslashes.az',        addcslashes("zoo['.']", 'a..z'));
out('stripcslashes.mixed',   stripcslashes('a\n\t\x41\101\q'));
out('quotemeta.basic',       quotemeta('1+1=2. (really?) [yes] $5 ^a*b\\c'));
out('htmlspecialchars.all',  htmlspecialchars('<a href="x">O\'k & co</a>'));
out('htmlspecialchars.compat', htmlspecialchars('"\'', ENT_COMPAT));
out('htmlspecialchars.none', htmlspecialchars('"\'', ENT_NOQUOTES));
out('htmlspecialchars.badutf', htmlspecialchars("a\xFFb"));
out('htmlspecialchars.twobad', htmlspecialchars("\xFF\xFE"));
out('htmlspecialchars.trunc', htmlspecialchars("\xE2\x82"));
out('htmlentities.german',   htmlentities('Grüße & <co>'));
out('hsc_decode.basic',      htmlspecialchars_decode('&lt;p&gt;&amp;&quot;&#039;&apos;'));
out('hsc_decode.apos',       htmlspecialchars_decode('&#39;|&#039;|&#x27;'));
out('html_entity_decode.mix', html_entity_decode('&copy; &#169; &#xA9; &nosuch; &amp; &#169'));
out('strip_tags.allow',      strip_tags('<p>Hi <b>there</b><!-- c --><br/></p>', '<b><br>'));
out('strip_tags.php',        strip_tags('a <? echo 1 ?> b <SCRIPT>x</SCRIPT>'));
out('strip_tags.ltspace',    strip_tags('a < b > c'));
out('strip_tags.unclosed',   strip_tags('a <b c'));
out('strip_tags.attrgt',     strip_tags('<a title=">">x</a>'));
out('strip_tags.nested',     strip_tags('<<b>>x'));
out('strip_tags.case',       strip_tags('<B>x</b>', '<b>'));

// ── encodings ───────────────────────────────────────────────────────────────
out('bin2hex.binary',        bin2hex("Hi\0\xFF"));
out('hex2bin.upper',         hex2bin('486900FF'));
out('base64_encode.basic',   base64_encode('Hello, World!'));
out('base64_decode.loose',   base64_decode("SGVsbG8s\nIFdvcmxkIQ=="));
out('urlencode.mixed',       urlencode('a b~c/d'));
out('rawurlencode.mixed',    rawurlencode('a b~c/d'));
out('urldecode.plus',        urldecode('a+b%20c'));
out('rawurldecode.plus',     rawurldecode('a+b%20c'));
out('urldecode.malformed',   urldecode('a%zz%2'));
out('qp_encode.german',      quoted_printable_encode('Grüße = Grüße'));
out('qp_encode.long',        quoted_printable_encode(str_repeat('a', 80)));
out('qp_encode.trailsp',     quoted_printable_encode("line \r\nnext"));
out('uuencode.abc',          convert_uuencode('abc'));
out('uuencode.a',            convert_uuencode('a'));
out('uudecode.roundtrip',    convert_uudecode(convert_uuencode("test\ntext text\r\n")));

// ── digests ─────────────────────────────────────────────────────────────────
out('md5.apple',             md5('apple'));
out('md5.empty',             md5(''));
out('sha1.apple',            sha1('apple'));
n('crc32.fox',               crc32('The quick brown fox jumped over the lazy dog.'));
n('crc32.empty',             crc32(''));

// ── sprintf ─────────────────────────────────────────────────────────────────
out('sprintf.basic',         sprintf('%s|%d|%%', 'hi', 42));
out('sprintf.widths',        sprintf('%5d|%-5d|%05d|%+d|%+d', 42, 42, 42, 42, -42));
out('sprintf.padchar',       sprintf("%'x10d", 42));
out('sprintf.padfloat',      sprintf("%'*10.3f", 3.14159));
out('sprintf.radix',         sprintf('%b|%o|%x|%X', 255, 255, 255, 255));
out('sprintf.negradix',      sprintf('%b|%x', -1, -1));
out('sprintf.unsigned',      sprintf('%u|%u', -1, 42));
out('sprintf.char',          sprintf('%c%c', 65, 97));
out('sprintf.exp',           sprintf('%e|%E', 1234.5678, 1234.5678));
out('sprintf.expprec',       sprintf('%.2e|%.0e', 1234.5678, 1234.5678));
out('sprintf.expzero',       sprintf('%e', 0.0));
out('sprintf.expneg',        sprintf('%e', -1234.5678));
out('sprintf.exptiny',       sprintf('%E', 1e-300));
out('sprintf.g',             sprintf('%g|%G', 0.00001234, 0.00001234));
out('sprintf.g1e8',          sprintf('%g', 100000000.0));
out('sprintf.g1234567',      sprintf('%g', 1234567.0));
out('sprintf.g0001',         sprintf('%g', 0.0001));
out('sprintf.gzero',         sprintf('%g', 0.0));
out('sprintf.gprec',         sprintf('%.3g|%.10g', 1234.5678, 1234.5678));
out('sprintf.fixed',         sprintf('%f|%.2f|%.0f', 1234.5678, 1234.5678, 1234.5678));
// Exact binary MIDPOINTS. PHP rounds these to the EVEN digit; a shortest-
// round-trip formatter rounds them away from zero, and the two disagree on
// every one of them. `%.2f` of 1.125 is the case that costs a cent.
out('sprintf.tie.f0',        sprintf('%.0f|%.0f|%.0f|%.0f|%.0f|%.0f', 0.5, 1.5, 2.5, 3.5, -0.5, -2.5));
out('sprintf.tie.f1',        sprintf('%.1f|%.1f|%.1f|%.1f', 7.25, -7.25, 0.25, 0.75));
out('sprintf.tie.f2',        sprintf('%.2f|%.2f|%.2f|%.2f', 1.125, -1.125, 2.375, 8.125));
out('sprintf.tie.f3',        sprintf('%.3f|%.3f', 1.0625, 0.0625));
out('sprintf.tie.e',         sprintf('%.1e|%.2e|%.0e|%.0e', 1.25, 1.125, 1.5, 2.5));
out('sprintf.tie.g',         sprintf('%.2g|%.2g|%.3g', 1.25, 0.125, 320065.0));
// A near-midpoint that is NOT one: 1.135 is really 1.13500000000000000888, so
// it rounds up in both. The pair is here so a 'fix' that rounds everything to
// even fails too.
out('sprintf.nottie',        sprintf('%.2f|%.2f|%.2f', 1.135, 0.045, 2.675));
// Above 2^53 the exact binary expansion is longer than the shortest one that
// round-trips, and PHP prints the exact one.
out('sprintf.exact1e25',     sprintf('%f', 1e25));
out('sprintf.exact1e17',     sprintf('%.2f', 1e17));
out('sprintf.exactmax',      sprintf('%.0f', 1.7976931348623157e308));
out('sprintf.subnormal',     @sprintf('%.3e|%.320f', 5e-324, 5e-324)); // 320 > PHP's cap, deliberately
// PHP caps a requested precision at 53 digits.
out('sprintf.preccap',       @sprintf('%.60f', 0.1)); // 60 > PHP's cap, deliberately
out('sprintf.prec53',        sprintf('%.53f', 0.1));
// The sign comes from the VALUE, not the sign bit: -0.0 loses it, -0.4 keeps it.
out('sprintf.negzero',       sprintf('%.2f|%.0f|%+.2f', -0.0, -0.4, -0.0));
// INF/-INF/NaN, and no padding is applied to any of them.
out('sprintf.nonfinite',     sprintf('%f|%e|%g|%E', INF, -INF, NAN, INF));
out('sprintf.nonfinitepad',  sprintf('[%10.2f][%-10.2f][%010.2f]', INF, INF, -INF));
out('sprintf.nonfinitestr',  sprintf('%s|%s', INF, -INF));
// A float too large for an integer WRAPS; a non-finite one is 0.
out('sprintf.intwrap',       @sprintf('%d|%d|%d|%d', 1e30, -1e30, INF, NAN)); // out-of-range casts warn
out('sprintf.strprec',       sprintf('%10.3s|%-10.3s|', 'abcdefg', 'abcdefg'));
out('sprintf.positional',    sprintf('%2$s %1$s', 'world', 'hello'));
out('sprintf.reused',        sprintf('%1$s %1$s', 'echo'));
out('sprintf.boolnull',      sprintf('%s|%s|%s', true, false, null));
out('sprintf.strtoint',      sprintf('%d|%d|%d', '12abc', 'abc', '3.9'));
out('sprintf.floatstr',      sprintf('%s|%s|%s|%s', 3.0, 0.1, 1e25, 1e-7));
out('sprintf.float1e8',      sprintf('%s', 100000000.0));
out('sprintf.floatthird',    sprintf('%s', 1 / 3));
out('sprintf.zeropadneg',    sprintf('%08.3f|%-08.3f', -1.5, -1.5));
out('sprintf.strpad',        sprintf('%5s|%-5s|%05s', 'ab', 'ab', 'ab'));
out('sprintf.zeroradix',     sprintf('%b|%x', 0, 0));

// ── multibyte ───────────────────────────────────────────────────────────────
n('mb_strlen.german',        mb_strlen('Grüße'));
n('strlen.german',           strlen('Grüße'));
n('mb_strlen.emoji',         mb_strlen('😀'));
out('mb_substr.pos',         mb_substr('Grüße', 2));
out('mb_substr.neg',         mb_substr('Grüße', -2));
out('mb_substr.len',         mb_substr('Grüße', 1, 2));
out('mb_substr.neglen',      mb_substr('Grüße', 1, -1));
posv('mb_strpos.german',      mb_strpos('Grüße', 'ß'));
posv('strpos.german',         strpos('Grüße', 'ß'));
posv('mb_strrpos.german',     mb_strrpos('Grüße', 'e'));
out('mb_strtoupper.german',  mb_strtoupper('Grüße'));
out('mb_strtolower.german',  mb_strtolower('GRÜSSE'));
out('mb_strtoupper.greek',   mb_strtoupper('αβγ'));
out('mb_strtolower.cyr',     mb_strtolower('ПРИВЕТ'));
out('mb_convert_case.title', mb_convert_case('mary had a LITTLE lamb', MB_CASE_TITLE));
out('mb_str_split.2',        implode('|', mb_str_split('Grüße', 2)));
out('mb_str_pad.both',       mb_str_pad('ü', 5, '-', STR_PAD_BOTH));
b('mb_check_encoding.good',  mb_check_encoding('Grüße', 'UTF-8'));
b('mb_check_encoding.bad',   mb_check_encoding("a\xFFb", 'UTF-8'));

// ── ctype ───────────────────────────────────────────────────────────────────
b('ctype_digit.empty',       ctype_digit(''));
b('ctype_digit.digits',      ctype_digit('0123'));
b('ctype_digit.negative',    ctype_digit('-1'));
b('ctype_alnum.spaced',      ctype_alnum('abc 123'));
b('ctype_punct.basic',       ctype_punct('!?-.,'));
b('ctype_space.all',         ctype_space(" \t\n\r\x0B\x0C"));
b('ctype_xdigit.bad',        ctype_xdigit('AG10'));

ksort($lines);
foreach ($lines as $label => $hex) echo "$label\t$hex\n";
fwrite(STDERR, count($lines) . " cases\n");
