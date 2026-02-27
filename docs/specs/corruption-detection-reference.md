# Corruption Detection Reference

**Sources:** VideoCorruptor research docs + Perplexity comprehensive reference.
**Purpose:** Maps known corruption types → what VCR should detect → whether remux can fix it.

---

## MP4/MOV Detection Map

### Category A: Box/Atom Structural Corruption

| ID | What to Check | How to Detect | Remux Fixes? | Severity |
|---|---|---|---|---|
| A1 | **Missing moov** | Scan for moov atom at start and end of file | NO — need moov reconstruction (reference file + mdat scan) | Critical |
| A2 | **Truncated file** | File size < expected from stco+stsz; incomplete write (USB disconnect, disk full, FAT32 4GB limit) | PARTIAL — recovers frames up to truncation | Critical |
| A3 | **Missing/corrupt ftyp** | First 4-8 bytes not a valid box; legacy MOV may legitimately lack ftyp | MAYBE — ffmpeg often handles | High |
| A4 | **Invalid box sizes** | Box size = 0 (not last box), negative, or extends past EOF; cascading parse failure | MAYBE — remux may skip bad boxes | Critical |
| A5 | **moov at end + truncation** | moov placed after mdat (no fast-start), file truncated — moov lost | NO — same as A1 | Critical |
| A6 | **Duplicate/injected moov** | Multiple moov atoms found (FCP7 bug: extra moov inside mdat) | YES — remux uses correct moov, strips extras | High |
| A7 | **Xtra atom injection** | Windows wmpnetwk.exe injects malformed `Xtra` atom | YES — remux strips or ignores | Medium |
| A8 | **Orphaned mdat** | mdat exists without any moov — raw data blob | NO — need full reconstruction from bitstream analysis | Critical |
| A9 | **moov not fast-start** | moov comes after mdat | YES — remux with `-movflags +faststart` | Low |

### Category B: Sample Table (stbl) Corruption

| ID | What to Check | How to Detect | Remux Fixes? | Severity |
|---|---|---|---|---|
| B1 | **stco/co64 offset mismatch** | Compare each offset against mdat byte range; offsets outside mdat | YES — remux rebuilds index | Critical |
| B2 | **Contradictory STSC and STCO** | Sample-to-chunk references nonexistent chunks; ffmpeg reports "contradictory STSC and STCO" | YES — remux recalculates | Critical |
| B3 | **stco overflow (>4GB)** | 32-bit stco used for files > 4GB — offsets wrap around; playback fails after ~4GB mark | YES — remux converts stco→co64 | High |
| B4 | **stsz corruption** | Sample size entries don't match actual frames; zero-size entries; sum ≠ mdat size | YES — remux skips bad entries | High |
| B5 | **stss (sync) corruption** | Keyframe index incorrect or missing; seeking broken | YES — remux regenerates | Medium |
| B6 | **stts/ctts corruption** | Decode/composition timing tables damaged; A/V desync, wrong speed | YES — remux recalculates | Medium |
| B7 | **stsd corruption** | Sample description damaged (SPS/PPS for H.264/H.265) | NO — decoder can't initialize | Critical |

### Category C: Fragmented MP4 (fMP4) Corruption

| ID | What to Check | How to Detect | Remux Fixes? | Severity |
|---|---|---|---|---|
| C1 | **Missing/corrupt moof** | Fragment metadata lost; mdat present but no index for segment | PARTIAL — remux can rebuild from mdat analysis | High |
| C2 | **moof/mdat size mismatch** | moof declares different sample count/sizes than mdat contains | YES — remux rewrites | High |
| C3 | **Missing sidx** | Segment index absent; seeking fails in DASH/HLS | YES — remux regenerates | Medium |
| C4 | **tfdt discontinuity** | Track fragment decode time jumps/overlaps between segments | YES — remux fixes continuity | Medium |
| C5 | **Missing mvex** | moov doesn't signal fragmentation; only first segment plays | YES — remux restructures | High |

### Category D: MOV-Specific Corruption

| ID | What to Check | How to Detect | Remux Fixes? | Severity |
|---|---|---|---|---|
| D1 | **Legacy MOV without ftyp** | Pre-2005 QuickTime file; valid but some parsers reject | YES — remux adds ftyp | Low |
| D2 | **cmov decompression failure** | Compressed movie atom can't decompress (zlib damage) | NO — moov inaccessible | Critical |
| D3 | **Reference movie broken** | `rmra` atom points to nonexistent external files | N/A — need source files | Medium |
| D4 | **ProRes container corruption** | Wrong frames inserted, frame repetition at regular intervals | YES — remux may fix ordering | Medium |

### Category E: A/V Synchronization Corruption

| ID | What to Check | How to Detect | Remux Fixes? | Severity |
|---|---|---|---|---|
| E1 | **Non-monotonous DTS** | Decode timestamps out of order or duplicated; progressive A/V desync | YES — remux recalculates | Medium |
| E2 | **Edit list (elst) corruption** | Timing offset entries incorrect; audio starts wrong | YES — remux can strip/rebuild elst | Medium |
| E3 | **VFR metadata inconsistency** | Variable frame rate metadata doesn't match actual timing; stuttering | YES — remux normalizes | Medium |
| E4 | **Audio byte corruption** | Invalid bytes in audio stream; decoder skips → progressive desync | NO — audio data damaged | Medium |

---

## Stream-Level Corruption (Both Containers)

### H.264 (AVC) Bitstream

| ID | What to Check | How to Detect | Remux Fixes? | Severity |
|---|---|---|---|---|
| BS1 | **SPS corruption/missing** | Parse avcC; validate SPS present and decodable | NO — total decode failure | Critical |
| BS2 | **PPS corruption/missing** | Parse avcC; validate PPS | NO — frames undecodable | Critical |
| BS3 | **IDR frame loss** | No NAL type 5 found; no clean entry point | NO — need transcode | Critical |
| BS4 | **NAL header corruption** | `forbidden_zero_bit` = 1, invalid `nal_unit_type` | NO — frame rejected | High |
| BS5 | **Slice header corruption** | Decode failure in specific slice, rest of frame may survive | NO — need transcode | High |
| BS6 | **Missing NAL start codes** | Boundary detection fails; NALs merge | NO — need transcode | High |
| BS7 | **Compressed data bit flips** | Random decode errors; macroblocking, color shifts | NO — need transcode or cut | Medium |
| BS8 | **Reference frame corruption** | Cascading artifacts through entire GOP (~30-250 frames) | NO — need transcode or cut | High |
| BS9 | **SEI message corruption** | Usually non-fatal; may lose HDR metadata, timecode, captions | YES — remux can strip SEI | Low |

### H.265 (HEVC) Additional

| ID | What to Check | How to Detect | Remux Fixes? |
|---|---|---|---|
| BS10 | **VPS corruption** | 2-byte NAL header, type 32 | NO — total failure |
| BS11 | **Tile boundary corruption** | Partial frame corruption in tile region only | NO — need transcode |
| BS12 | **WPP entry point corruption** | Multi-threaded decode fails | NO — need transcode |

### Audio Bitstream

| ID | What to Check | How to Detect | Remux Fixes? |
|---|---|---|---|
| AS1 | **AAC ADTS header corruption** | Frame skipped, progressive desync | NO |
| AS2 | **PCM sample corruption** | Clicks, pops, noise bursts | NO |
| AS3 | **Audio frame size mismatch** | Cascading decoder errors | NO |

---

## MXF Detection Map

### Category F: Partition & Structure

| ID | What to Check | How to Detect | Remux Fixes? | Severity |
|---|---|---|---|---|
| F1 | **Missing Header Partition** | First 16 bytes don't match header partition key UL | NO — complete parse failure | Critical |
| F2 | **Missing/damaged Footer** | No footer partition; recording aborted; metadata "open & incomplete" | YES — remux creates footer | High |
| F3 | **Partition Pack corruption** | Invalid kind byte (14) or status byte (15) in partition pack UL | NO — can't identify partition type | Critical |
| F4 | **KLV stream break** | No valid SMPTE key at expected position; gap or garbage | PARTIAL — remux scans forward, bridges with KLV Fill | High |
| F5 | **Unable to resync KLV** | After break, no valid key found before EOF | NO — remaining data unrecoverable | Critical |
| F6 | **Invalid KLV lengths** | BER decode gives impossible value (> remaining file, negative) | MAYBE — cascading failure | Critical |
| F7 | **Missing RIP** | Random Index Pack absent or corrupt | YES — remux rebuilds | Low |
| F8 | **Broken partition chain** | PreviousPartition/FooterPartition offsets wrong | YES — remux rebuilds chain | Medium |

### Category G: Metadata Corruption

| ID | What to Check | How to Detect | Remux Fixes? | Severity |
|---|---|---|---|---|
| G1 | **Primer Pack corruption** | Local tag → UL mapping damaged; can't decode metadata sets | NO — need reconstruction from standard defaults | Critical |
| G2 | **Header Metadata corruption** | Preface/packages/tracks invalid | NO — need reconstruction or reference file | Critical |
| G3 | **Essence Descriptor corruption** | Wrong resolution, framerate, codec UL in descriptor | YES — remux can detect actual format from bitstream | High |
| G4 | **Index Table corruption** | Entries point to wrong offsets | YES — remux rebuilds from essence scan | High |
| G5 | **Timecode track damage** | Per-frame timecode entries corrupted | PARTIAL — remux preserves what's readable | Medium |
| G6 | **Package/track linkage broken** | Audio tracks mapped wrong, OP1b confusion | YES — remux re-links | High |

### Category H: Essence Container Corruption

| ID | What to Check | How to Detect | Remux Fixes? | Severity |
|---|---|---|---|---|
| H1 | **Unfinalized recording** | Camera crash; Body has essence but Header/Footer incomplete; may produce .RSV or .TMP | PARTIAL — need header reconstruction | Critical |
| H2 | **Interleaved junk data** | Non-essence data mixed with A/V (common at 0x80000 boundaries on P2 card recovery) | YES — remux filters by essence UL | High |
| H3 | **Essence Element UL mismatch** | KLV key doesn't match header declaration | NO — parser confusion | High |
| H4 | **Partial frame write** | Last frame(s) incomplete | PARTIAL — remux drops incomplete frames | Medium |
| H5 | **KAG alignment violation** | Essence not aligned to KLV Alignment Grid | YES — remux realigns | Low |

### Category I: Card/Filesystem Recovery

| ID | What to Check | How to Detect | Remux Fixes? | Severity |
|---|---|---|---|---|
| I1 | **Formatted/deleted card** | No filesystem; raw essence on disk | NO — need cluster-by-cluster scan + full reconstruction | Critical |
| I2 | **P2 card HFS corruption** | HFS damaged; MXF files fragmented across non-contiguous clusters | NO — need data recovery first | Critical |
| I3 | **RSV file recovery** | Sony .RSV file (incomplete MXF/MP4); rename + reference file needed | PARTIAL — remux after reconstruction | High |
| I4 | **Partial overwrite** | New recording partially overwrites old; mix of two recordings | NO — need manual separation | Critical |

### Codec-Specific (Within Essence Data)

| Codec | Temporal Behavior | Key Checks | Remux Fixes? |
|---|---|---|---|
| **DNxHD/DNxHR** | All-intra (per-frame only) | Signature 0x00000280; CID matches profile; MB offset table valid | NO |
| **ProRes** | All-intra (per-frame only) | "icpf" signature; slice index valid; QM tables sensible | NO |
| **MPEG-2 Long-GOP** | Cascading through GOP | Sequence headers valid; I-frame decode; GOP structure | NO |
| **MPEG-2 I-only (D-10/IMX)** | Per-frame only | Same checks, no cascade | NO |
| **JPEG2000** | All-intra (per-frame only) | SOC/SIZ/COD/QCD markers valid; tile structure | NO |

---

## Storage & Transfer Corruption (All Containers)

| ID | Type | How to Detect | Notes |
|---|---|---|---|
| ST1 | **Bit rot / data decay** | CRC/checksum mismatch; random decode errors | Gradual; may affect scattered frames |
| ST2 | **Bad sectors** | Concentrated errors at specific file regions | OS may report I/O errors |
| ST3 | **Incomplete transfer** | File size doesn't match source; truncation | Check against expected size |
| ST4 | **FAT32 4GB limit** | File exactly 4GB or recording stops at 4GB | Common with cameras on SD cards |
| ST5 | **Recovery fragmentation** | Out-of-order data from file recovery tool | Scattered corruption patterns |
| ST6 | **Zero-filled regions** | Large blocks of 0x00 in mdat/essence | Power loss during recording |
| ST7 | **Encryption/DRM damage** | DRM metadata corrupt; content undecryptable | Usually unrecoverable without keys |

---

## Detection Priority for VCR

### Tier 1: Container Checks (Fast, No Decode)
1. Validate box/atom tree (MP4/MOV) — every box size valid, no overflow
2. Check ftyp presence and brand validity
3. Check moov presence and completeness (all required sub-boxes)
4. For fMP4: validate moof→mdat pairing, mvex, sidx, tfdt continuity
5. Check index tables point within valid ranges (stco < file size, within mdat)
6. Verify file not truncated (expected size vs actual)
7. Detect stco overflow on files > 4GB (32-bit vs 64-bit)
8. Detect orphaned mdat (mdat present, moov absent)
9. Check for fast-start (moov position)

### Tier 2: Metadata Consistency (Fast)
1. Duration: mvhd vs stts sum vs actual stream
2. Resolution: metadata vs codec config (SPS/avcC)
3. Frame count: index entries vs expected from duration×fps
4. Track completeness: video track present, audio track present
5. Cross-validate stco/co64 offsets against mdat boundaries
6. Validate stsc → stco referencing (no orphaned chunk references)
7. Check stsd codec configuration (parse SPS/PPS from avcC/hvcC)

### Tier 3: Frame-by-Frame Decode (Slow)
1. Decode every frame via AVAssetReader/ffmpeg
2. Check for decode failures (frame-level errors)
3. Detect timestamp gaps (PTS discontinuities)
4. Detect non-monotonous DTS
5. Count successfully decoded frames vs expected
6. Identify corruption location (timestamp + frame number)
7. Check for zero-filled regions in mdat

### Tier 4: Deep Analysis (Future/v2)
1. NAL unit parsing (validate lengths, types, headers, forbidden_zero_bit)
2. SPS/PPS validation against avcC
3. GOP structure analysis (keyframe spacing, reference chain)
4. Bitstream-level checks (codec-specific: DNxHD signature, ProRes "icpf", MPEG-2 start codes)
5. Audio frame boundary validation

---

## Repair Decision Tree

```
File loaded
│
├── Container parse fails?
│   ├── moov missing entirely
│   │   ├── Have reference file (same camera/settings)?
│   │   │   → Reconstruct moov from reference + mdat bitstream scan (v2)
│   │   └── No reference?
│   │       → "Unrecoverable without reference file" + suggest untrunc
│   ├── moov present but truncated
│   │   → Remux with error tolerance: ffmpeg -err_detect ignore_err
│   ├── ftyp missing/corrupt
│   │   → Try remux anyway (ffmpeg often handles)
│   ├── File truncated (moov at start, mdat cut short)
│   │   → Remux to recover frames up to truncation point
│   ├── File truncated (moov at end, lost)
│   │   → Same as moov missing
│   ├── Duplicate moov (A6)
│   │   → Remux (uses correct moov, strips extras)
│   └── Invalid box sizes
│       → Try remux with error tolerance
│
├── Container OK, index issues?
│   ├── stco offsets bad → Remux (rebuilds index)
│   ├── stco overflow >4GB → Remux (converts stco→co64)
│   ├── Contradictory STSC/STCO → Remux (recalculates)
│   ├── Timestamps wrong (stts/ctts) → Remux (recalculates timing)
│   ├── A/V desync → Remux (re-interleave with corrected timing)
│   └── Fast-start missing → Remux with -movflags +faststart
│
├── Container + index OK, decode errors?
│   ├── SPS/PPS corrupt → "Critical: codec config damaged, remux won't help"
│   ├── Errors in < 5% of frames → "Remux may help; transcode recommended" (v2)
│   ├── Errors in 5-30% → "Remux unlikely to help; transcode or cut" (v2)
│   ├── Errors in > 30% → "Severely corrupted; partial recovery possible"
│   └── Zero-filled regions → "Missing data; frames at [timestamps] unrecoverable"
│
├── fMP4 specific?
│   ├── Missing moof → Rebuild from mdat analysis
│   ├── moof/mdat mismatch → Remux
│   ├── tfdt discontinuity → Remux (fixes timeline)
│   └── Missing sidx/mvex → Remux (adds missing structures)
│
└── Everything clean → "No issues found"
```

---

## Repair Strategies Reference

### Remux (MVP — what VCR does first)
```bash
# Standard error-tolerant remux
ffmpeg -err_detect ignore_err -i broken.mp4 -c copy repaired.mp4

# With fast-start
ffmpeg -err_detect ignore_err -i broken.mp4 -c copy -movflags +faststart repaired.mp4

# Force container format
ffmpeg -err_detect ignore_err -i broken.mp4 -c copy -f mov repaired.mov
```

### Advanced Repair (v2)
| Strategy | When | Tool |
|---|---|---|
| Moov reconstruction | A1, A5, A8 — moov missing | untrunc (reference-based), or custom mdat scanner |
| Transcode bad sections | BS7, BS8 — decode errors in specific frames | ffmpeg with segment selection |
| Cut bad sections | Clustered errors | ffmpeg -ss/-to to extract clean segments |
| Index rebuild from mdat | B1-B4 — index tables corrupt | Scan mdat for NAL boundaries, rebuild stbl |
| stco→co64 conversion | B3 — 4GB overflow | MP4Box or custom |

---

## Tools Reference (macOS)

### Analysis
| Tool | Install | Use For |
|---|---|---|
| ffprobe | bundled with ffmpeg | Stream analysis, frame-level inspection |
| MP4Box (GPAC) | `brew install gpac` | MP4 box inspection, manipulation |
| mp4dump (Bento4) | `brew install bento4` | Detailed box/atom dumping |
| MediaInfo | `brew install mediainfo` | Comprehensive metadata extraction |

### Repair
| Tool | Use For |
|---|---|
| ffmpeg (`-err_detect ignore_err -c copy`) | Error-tolerant remux |
| untrunc (anthwlock fork) | Reference-based moov reconstruction |
| MP4Box | MP4 structure repair/rewrite |

### Libraries
| Library | Language | Use For |
|---|---|---|
| AVFoundation | Swift (native) | MP4/MOV reading, frame-by-frame decode |
| libavformat (FFmpeg) | C | Container format reading/writing |
| libMXF (freeMXF.org) | C | MXF reading/writing |
| mp4parse-rust (Mozilla) | Rust (FFI to Swift) | Fast MP4 parsing |

---

## Player Tolerance (Testing Reference)

| Player | Tolerance | Notes |
|---|---|---|
| VLC | Highest | Best for "is it playable at all" |
| mpv | High | Good error reporting |
| FFplay | High | Most verbose error output |
| QuickTime Player | Low | Strict Apple compliance |
| AVFoundation | Low-Medium | What VCR's scan engine uses |
| Browsers | Medium | Varies by browser/codec |

---

*Derived from VideoCorruptor research + Perplexity reference. Update as detection engine reveals new patterns.*
