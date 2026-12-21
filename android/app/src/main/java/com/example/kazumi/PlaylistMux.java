package com.example.kazumi;

import android.media.*;
import androidx.media3.common.*;
import androidx.media3.common.util.*;
import androidx.media3.extractor.*;
import androidx.media3.extractor.ts.*;
import java.io.*;
import java.util.*;

// Android's TS extractor on Quest may return an entire AAC PES as one sample
// and omit the last video access unit. Parse PES boundaries before decoding.
final class PlaylistMux implements ExtractorOutput {
    private final Map<Integer, Stream> streams = new LinkedHashMap<>();
    final List<MediaFormat> formats = new ArrayList<>();
    final List<Sample> samples = new ArrayList<>();
    static final class Sample {
        int track, size;
        long position, pts;
        boolean key;
    }
    private final OutputStream output;
    private long written;
    long origin = Long.MAX_VALUE;
    private PlaylistMux(OutputStream output) {
        this.output = output;
    }

    static void convert(EpisodeInput source, File path, EpisodeEncoder.Control control)
        throws Exception {
        parse(source, path, control, 0);
        // Some AVC streams omit access unit delimiters. In this case Media3
        // needs to infer boundaries from slice headers instead.
        if (source.index.samples.stream().noneMatch(s
                -> source.index.formats.get(s.track)
                       .getString(MediaFormat.KEY_MIME)
                       .startsWith("video/"))) {
            parse(source, path, control, DefaultTsPayloadReaderFactory.FLAG_DETECT_ACCESS_UNITS);
        }
    }
    static void parse(EpisodeInput source, File path, EpisodeEncoder.Control control, int flags)
        throws Exception {
        TsExtractor parser = new TsExtractor(TsExtractor.MODE_SINGLE_PMT, new TimestampAdjuster(0),
            new DefaultTsPayloadReaderFactory(flags));
        try (OutputStream stream = new BufferedOutputStream(new FileOutputStream(path))) {
            PlaylistMux out = new PlaylistMux(stream);
            source.index = out;
            parser.init(out);
            long[] pos = {0};
            DefaultExtractorInput input = new DefaultExtractorInput((buf, off, n) -> {
                int read = source.readAt(pos[0], buf, off, n);
                if (read > 0)
                    pos[0] += read;
                return read;
            }, 0, C.LENGTH_UNSET);
            PositionHolder seek = new PositionHolder();
            long next = 0;
            while (parser.read(input, seek) == Extractor.RESULT_CONTINUE) {
                if (pos[0] >= next) {
                    if (path.getUsableSpace() < (256L << 20))
                        throw new IOException("存储空间不足");
                    control.pace(
                        (int) (pos[0] >> 10), (int) (source.size >> 10), path.length(), "整理分片");
                    next = pos[0] + (2 << 20);
                }
            }
        } finally {
            parser.release();
        }
    }
    public TrackOutput track(int id, int type) {
        if (type != C.TRACK_TYPE_VIDEO && type != C.TRACK_TYPE_AUDIO)
            return new DiscardingTrackOutput();
        return streams.computeIfAbsent(id, key -> new Stream());
    }
    public void endTracks() {}
    public void seekMap(SeekMap map) {}
    private final class Stream implements TrackOutput {
        int track = -1, length;
        byte[] data = new byte[65536];
        public void format(Format next) {
            if (track < 0) {
                track = formats.size();
                formats.add(MediaFormatUtil.createMediaFormatFromFormat(next));
            }
        }
        void ensure(int n) {
            if (length + n > 8 << 20)
                throw new IllegalStateException("视频包过大");
            if (length + n > data.length)
                data = Arrays.copyOf(data, Math.max(length + n, data.length * 2));
        }
        public void sampleData(ParsableByteArray p, int n, int part) {
            ensure(n);
            p.readBytes(data, length, n);
            length += n;
        }
        public int sampleData(DataReader p, int n, boolean eof, int part) throws IOException {
            ensure(n);
            int got = p.read(data, length, n);
            if (got > 0)
                length += got;
            else if (!eof)
                throw new EOFException();
            return got;
        }
        public void sampleMetadata(long t, int flags, int size, int offset, CryptoData crypto) {
            if (crypto != null || t == C.TIME_UNSET)
                throw new IllegalArgumentException("分片时间戳或格式不支持");
            int at = length - offset - size;
            if (track < 0 || size <= 0 || at < 0)
                throw new IllegalStateException("分片格式异常");
            origin = Math.min(t, origin);
            Sample sample = new Sample();
            sample.track = track;
            sample.size = size;
            sample.pts = t;
            sample.position = written;
            sample.key = (flags & C.BUFFER_FLAG_KEY_FRAME) != 0;
            samples.add(sample);
            try {
                output.write(data, at, size);
            } catch (IOException e) {
                throw new UncheckedIOException(e);
            }
            written += size;
            System.arraycopy(data, length - offset, data, 0, offset);
            length = offset;
        }
    }
}
