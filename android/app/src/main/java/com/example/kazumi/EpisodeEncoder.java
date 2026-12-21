package com.example.kazumi;

import static android.media.MediaCodec.*;
import static android.media.MediaFormat.*;

import android.media.*;
import android.view.Surface;
import java.io.*;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.util.*;
import java.util.zip.*;

public final class EpisodeEncoder {
    public interface Control {
        int pace(int frames, int total, long bytes, String stage) throws Exception;
    }
    private final File folder;
    private final int mode;
    private final int targetHeight;
    private final AnimeSurface.Assets assets;
    private final Control control;
    private final List<Long> pts = new ArrayList<>();
    private final List<File> chunks = new ArrayList<>();
    private int w, h, outW, outH, rate, bitrate, timeScale, video, done;
    private long bytes;
    private MediaFormat source, output;
    private String signature;
    private String encoderName;
    private final ByteBuffer packet = ByteBuffer.allocateDirect(8 << 20);
    private static final int RESERVE = 256 << 20;
    private static final String AVC = MIMETYPE_VIDEO_AVC;

    EpisodeEncoder(File folder, int mode, int targetHeight, AnimeSurface.Assets assets, Control control) {
        this.folder = folder;
        this.mode = mode;
        this.targetHeight = targetHeight;
        this.assets = assets;
        this.control = control;
    }

    int getOutputHeight() {
        return outH;
    }
    private void space(long amount) throws IOException {
        if (folder.getUsableSpace() < RESERVE + amount)
            throw new IOException("存储空间不足，请释放空间后重试");
    }
    private static void require(boolean yes, String why) throws IOException {
        if (!yes)
            throw new IOException(why);
    }
    private static int track(MediaExtractor ex, String prefix) throws IOException {
        for (int i = 0; i < ex.getTrackCount(); i++)
            if (ex.getTrackFormat(i).getString(KEY_MIME).startsWith(prefix))
                return i;
        throw new IOException("没有可处理的视频轨");
    }
    private static String hardware(String mime, boolean enc) throws IOException {
        for (MediaCodecInfo c : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos())
            if (c.isEncoder() == enc && c.isHardwareAccelerated()
                && Arrays.asList(c.getSupportedTypes()).contains(mime))
                return c.getName();
        throw new IOException("无硬件编解码器 " + mime);
    }
    private static String hardwareEncoder(String mime, int width, int height) throws IOException {
        for (MediaCodecInfo c : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
            if (!c.isEncoder() || !c.isHardwareAccelerated()
                || !Arrays.asList(c.getSupportedTypes()).contains(mime))
                continue;
            try {
                MediaCodecInfo.VideoCapabilities caps = c.getCapabilitiesForType(mime).getVideoCapabilities();
                if (caps != null && caps.isSizeSupported(width, height))
                    return c.getName();
            } catch (RuntimeException ignored) { }
        }
        throw new IOException("硬件编码器不支持目标分辨率 " + width + "×" + height);
    }
    private void scan(EpisodeInput input) throws Exception {
        EpisodeInput.Reader ex = input.open();
        try {
            video = 0;
            while (video < ex.getTrackCount()
                && !ex.getTrackFormat(video).getString(KEY_MIME).startsWith("video/"))
                video++;
            require(video < ex.getTrackCount(), "没有可处理的视频轨");
            source = ex.getTrackFormat(video);
            w = source.getInteger(KEY_WIDTH);
            h = source.getInteger(KEY_HEIGHT);
            outH = targetHeight > 0 ? targetHeight : h;
            outW = Math.max(2, ((int) Math.round((double) w * outH / h)) & ~1);
            encoderName = hardwareEncoder(AVC, outW, outH);
            int transfer = source.getInteger(KEY_COLOR_TRANSFER, 0);
            require(
                transfer != COLOR_TRANSFER_ST2084 && transfer != COLOR_TRANSFER_HLG, "暂不支持 HDR");
            require(source.getInteger(KEY_ROTATION, 0) == 0, "暂不支持旋转视频");
            ex.selectTrack(video);
            while (ex.getSampleTrackIndex() >= 0) {
                if (pts.size() % 512 == 0)
                    control.pace(0, 0, 0, "检查视频");
                pts.add(ex.getSampleTime());
                ex.advance();
            }
            Collections.sort(pts);
            require(pts.size() > 1 && pts.get(0) >= 0, "源视频时间戳无效");
            for (int i = 1; i < pts.size(); i++) require(pts.get(i) > pts.get(i - 1), "分片时间戳重复");
            long span = pts.get(pts.size() - 1) - pts.get(0);
            long expected = input.playlist ? input.duration : source.getLong(KEY_DURATION, 0);
            require(expected == 0 || Math.abs(span - expected) < Math.max(500000L, expected / 1000),
                "源视频时长不匹配");
            rate = (int) Math.max(1, Math.min(120, Math.round((pts.size() - 1) * 1e6 / span)));
            // Bound the cost of re-encoding low bitrate downloads while giving
            // restored line art room for additional detail and frequent IDRs.
            double pixels = outW * (double) outH * rate;
            double sourceRate = input.size * 8e6 / span;
            bitrate = (int) Math.max(1000000,
                Math.min(40000000, Math.min(pixels * 0.22, Math.max(pixels * 0.12, sourceRate * 2.0))));
            long seconds = Math.max(1, (span + 999_999L) / 1_000_000L);
            // Android stores a signed 32-bit movie duration on some MP4 paths.
            // Keep microsecond precision when the episode duration permits it.
            timeScale = (int) Math.max(90_000L,
                Math.min(1_000_000L, Integer.MAX_VALUE / seconds));
            signature = "Anime4K-v4.0-r1:" + mode + ":" + input.identity() + ":" + outW + "x" + outH + ":"
                + rate + ":" + bitrate + ":avc:gop0.5:" + encoderName + ":" + pts.size();
        } finally {
            ex.release();
        }
    }
    private MediaFormat format() {
        MediaFormat f = createVideoFormat(AVC, outW, outH);
        f.setInteger(KEY_FRAME_RATE, rate);
        f.setInteger(KEY_BIT_RATE, bitrate);
        f.setInteger(KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface);
        f.setFloat(KEY_I_FRAME_INTERVAL, 0.5f);
        f.setInteger(KEY_MAX_B_FRAMES, 0);
        f.setInteger(KEY_PRIORITY, 1);
        f.setInteger(KEY_BITRATE_MODE, MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_VBR);
        for (String key : new String[] {KEY_COLOR_RANGE, KEY_COLOR_STANDARD, KEY_COLOR_TRANSFER,
                 KEY_PIXEL_ASPECT_RATIO_WIDTH, KEY_PIXEL_ASPECT_RATIO_HEIGHT})
            if (source.containsKey(key))
                f.setInteger(key, source.getInteger(key));
        return f;
    }

    // Each published chunk starts at a sync frame. Store exact original PTS, not rounded MP4 deltas.
    private DataOutputStream writer;
    private CheckedOutputStream checked;
    private FileOutputStream raw;
    private long first;
    private File temporary() {
        return new File(folder, "writing.tmp");
    }
    private void write(ByteBuffer buffer, BufferInfo info) throws Exception {
        require(done < pts.size() && Math.abs(pts.get(done) - info.presentationTimeUs) <= 2,
            "编码时间戳不一致");
        boolean sync = (info.flags & BUFFER_FLAG_KEY_FRAME) != 0;
        if (writer != null && sync && info.presentationTimeUs - first >= 9_900_000)
            seal();
        if (writer == null) {
            require(sync, "缺少片段关键帧");
            first = info.presentationTimeUs;
            raw = new FileOutputStream(temporary());
            checked = new CheckedOutputStream(new BufferedOutputStream(raw), new CRC32());
            writer = new DataOutputStream(checked);
            writer.writeUTF(signature);
            for (String key : new String[] {"csd-0", "csd-1"}) {
                ByteBuffer csd = output.getByteBuffer(key).duplicate();
                byte[] b = new byte[csd.remaining()];
                csd.get(b);
                writer.writeInt(b.length);
                writer.write(b);
            }
        }
        writer.writeLong(pts.get(done++));
        writer.writeBoolean(sync);
        writer.writeInt(info.size);
        while (buffer.hasRemaining()) {
            int count = Math.min(buffer.remaining(), scratch.length);
            buffer.get(scratch, 0, count);
            writer.write(scratch, 0, count);
        }
    }
    private final byte[] scratch = new byte[65536];
    private void seal() throws IOException {
        writer.writeLong(-1);
        writer.writeLong(checked.getChecksum().getValue());
        writer.flush();
        raw.getFD().sync();
        writer.close();
        writer = null;
        File saved = new File(folder, chunks.size() + ".part");
        require(temporary().renameTo(saved), "片段保存失败");
        chunks.add(saved);
        bytes += saved.length();
    }

    private int read(File file, int frame, MediaMuxer mux, int target) throws Exception {
        try (CheckedInputStream sum = new CheckedInputStream(
                 new BufferedInputStream(new FileInputStream(file)), new CRC32());
             DataInputStream in = new DataInputStream(sum)) {
            require(signature.equals(in.readUTF()), "处理参数变化");
            MediaFormat config = format();
            for (String key : new String[] {"csd-0", "csd-1"}) {
                int n = in.readInt();
                require(n > 0 && n <= 65536, "编码头异常");
                byte[] b = new byte[n];
                in.readFully(b);
                config.setByteBuffer(key, ByteBuffer.wrap(b));
            }
            match(config);
            int start = frame;
            BufferInfo info = new BufferInfo();
            for (long t = in.readLong(); t != -1; t = in.readLong()) {
                if (frame % 24 == 0)
                    control.pace(frame, pts.size(), bytes, mux == null ? "校验断点" : "合并");
                boolean sync = in.readBoolean();
                require((frame != start || sync) && frame < pts.size() && pts.get(frame) == t,
                    "断点时间不匹配");
                int size = in.readInt();
                require(size > 0 && size <= packet.capacity(), "非法片段");
                packet.clear();
                while (packet.position() < size) {
                    int n = Math.min(size - packet.position(), scratch.length);
                    in.readFully(scratch, 0, n);
                    packet.put(scratch, 0, n);
                }
                if (mux != null) {
                    pumpAudio(t);
                    packet.flip();
                    info.set(0, size, t, sync ? BUFFER_FLAG_KEY_FRAME : 0);
                    mux.writeSampleData(target, packet, info);
                }
                frame++;
            }
            long crc = sum.getChecksum().getValue();
            require(start < frame && crc == in.readLong() && in.read() == -1, "片段校验失败");
            return frame;
        }
    }
    private void match(MediaFormat next) throws IOException {
        if (output != null)
            for (String key : new String[] {"csd-0", "csd-1"})
                require(
                    output.getByteBuffer(key).duplicate().equals(next.getByteBuffer(key).duplicate()),
                    "硬件编码参数已变化，请取消后重建");
        else
            output = next;
    }
    private void recover() throws Exception {
        temporary().delete();
        for (int i = 0;; i++) {
            File prev = new File(folder, i + ".part");
            if (!prev.exists())
                break;
            control.pace(done, pts.size(), bytes, "校验断点");
            try {
                done = read(prev, done, null, 0);
            } catch (IOException corrupt) {
                if (i == 0)
                    output = null;
                break;
            }
            chunks.add(prev);
            bytes += prev.length();
        }
        for (File f : Objects.requireNonNull(folder.listFiles()))
            if (f.getName().endsWith(".part") && !chunks.contains(f))
                Files.delete(f.toPath());
    }
    private void encode(EpisodeInput input) throws Exception {
        EpisodeInput.Reader ex = input.open();
        MediaCodec decoder = null, encoder = null;
        Surface surface = null;
        AnimeSurface gpu = new AnimeSurface();
        try {
            ex.selectTrack(video);
            if (done > 0)
                ex.seekTo(pts.get(done), MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
            encoder = MediaCodec.createByCodecName(encoderName);
            encoder.configure(format(), null, null, CONFIGURE_FLAG_ENCODE);
            surface = encoder.createInputSurface();
            encoder.start();
            gpu.open(surface, outW, outH, mode, assets);
            decoder = MediaCodec.createByCodecName(hardware(source.getString(KEY_MIME), false));
            source.setInteger(KEY_PRIORITY, 1);
            source.setInteger(KEY_ALLOW_FRAME_DROP, 0);
            decoder.configure(source, gpu.input, null, 0);
            decoder.start();
            boolean eof = false, drained = false;
            BufferInfo info = new BufferInfo();
            int submitted = done, idle = 0;
            while (true) {
                require(++idle < 6000, "硬件编解码器超时");
                int out =
                    encoder.dequeueOutputBuffer(info, drained || submitted - done >= 8 ? 4000 : 0);
                if (out == INFO_OUTPUT_FORMAT_CHANGED)
                    match(encoder.getOutputFormat());
                if (out >= 0) {
                    idle = 0;
                    if (info.size > 0 && (info.flags & BUFFER_FLAG_CODEC_CONFIG) == 0)
                        write(encoder.getOutputBuffer(out), info);
                    encoder.releaseOutputBuffer(out, false);
                    if ((info.flags & BUFFER_FLAG_END_OF_STREAM) != 0)
                        break;
                    continue;
                }
                if (drained || submitted - done >= 8)
                    continue;
                if (!eof) {
                    int i = decoder.dequeueInputBuffer(1000);
                    if (i >= 0) {
                        int n = ex.readSampleData(decoder.getInputBuffer(i), 0);
                        eof = n < 0;
                        decoder.queueInputBuffer(i, 0, Math.max(n, 0), eof ? 0 : ex.getSampleTime(),
                            eof ? BUFFER_FLAG_END_OF_STREAM : 0);
                        if (!eof)
                            ex.advance();
                    }
                }
                int i = decoder.dequeueOutputBuffer(info, 3000);
                if (i < 0)
                    continue;
                idle = 0;
                boolean render = info.size > 0 && submitted < pts.size()
                    && info.presentationTimeUs >= pts.get(submitted);
                if (render) {
                    require(info.presentationTimeUs == pts.get(submitted), "解码缺帧，已停止合并");
                    if (submitted % 24 == 0)
                        space(bytes + (writer == null ? 0 : writer.size()));
                    int delay = control.pace(
                        done, pts.size(), bytes + (writer == null ? 0 : writer.size()), "处理");
                    decoder.releaseOutputBuffer(i, true);
                    gpu.draw(pts.get(submitted++), delay);
                } else
                    decoder.releaseOutputBuffer(i, false);
                if ((info.flags & BUFFER_FLAG_END_OF_STREAM) != 0) {
                    drained = true;
                    encoder.signalEndOfInputStream();
                }
            }
            require(done == pts.size(), "视频帧数不完整");
            if (writer != null)
                seal();
        } finally {
            ex.release();
            if (decoder != null)
                decoder.release();
            gpu.close();
            if (surface != null)
                surface.release();
            if (encoder != null)
                encoder.release();
            if (writer != null)
                writer.close();
            temporary().delete();
        }
    }

    private EpisodeInput.Reader audio;
    private MediaMuxer mux;
    private final Map<Integer, Integer> audioTracks = new HashMap<>();
    private final ByteBuffer sound = ByteBuffer.allocateDirect(1 << 20);
    private final BufferInfo audioInfo = new BufferInfo();
    private void pumpAudio(long end) throws IOException {
        while (!audioTracks.isEmpty() && audio.getSampleTrackIndex() >= 0
            && audio.getSampleTime() <= end) {
            long t = audio.getSampleTime();
            if (t >= 0) {
                sound.clear();
                int n = audio.readSampleData(sound, 0);
                require(n > 0, "音轨读取失败");
                audioInfo.set(0, n, t, BUFFER_FLAG_KEY_FRAME);
                mux.writeSampleData(audioTracks.get(audio.getSampleTrackIndex()), sound, audioInfo);
            }
            audio.advance();
        }
    }
    private void assemble(EpisodeInput input, File pending) throws Exception {
        space(bytes + input.size / 10);
        audio = input.open();
        try {
            mux = new MediaMuxer(pending.getPath(), MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4);

            MediaFormat videoFormat = new MediaFormat(output);
            videoFormat.setInteger("time-scale", timeScale);
            int target = mux.addTrack(videoFormat);
            for (int i = 0; i < audio.getTrackCount(); i++) {
                MediaFormat f = audio.getTrackFormat(i);
                if (MIMETYPE_AUDIO_AAC.equals(f.getString(KEY_MIME))) {
                    audioTracks.put(i, mux.addTrack(f));
                    audio.selectTrack(i);
                }
            }
            mux.start();
            int frame = 0;
            for (File chunk : chunks) {
                control.pace(frame, pts.size(), bytes + pending.length(), "合并");
                space(chunk.length());
                frame = read(chunk, frame, mux, target);
            }
            pumpAudio(Long.MAX_VALUE);
            mux.stop();
        } catch (Throwable failure) {
            // A stopped muxer creates an MP4 that cannot be resumed. Preserve
            // compressed checkpoints and remove only this incomplete container.
            pending.delete();
            throw failure;
        } finally {
            audio.release();
            if (mux != null)
                mux.release();
        }
        MediaExtractor verify = new MediaExtractor();
        try {
            verify.setDataSource(pending.getPath());
            int v = track(verify, "video/");
            require(verify.getTrackCount() == 1 + audioTracks.size(), "音轨不完整");
            verify.selectTrack(v);
            long previousInput = pts.get(0);
            long previousOutput = -1;
            for (int i = 0; i < pts.size(); i++) {
                if (i % 48 == 0)
                    control.pace(i, pts.size(), bytes + pending.length(), "验证");
                require(verify.getSampleTrackIndex() == v && verify.getSampleSize() > 0,
                    "成品视频帧缺失或次序异常 " + i);
                long actual = verify.getSampleTime();
                if (i == 0) {
                    long frameSpan = pts.get(1) - pts.get(0);
                    require(actual >= 0 && Math.abs(actual - pts.get(0)) < Math.max(4_000L, frameSpan / 4),
                        "成品起始时间戳异常");
                } else {
                    long expectedSpan = pts.get(i) - previousInput;
                    long actualSpan = actual - previousOutput;
                    // Container timescales round each timestamp. Compare the
                    // frame interval, not an ever-growing absolute drift.
                    long tolerance = Math.max(2_000L, expectedSpan / 4);
                    require(expectedSpan > 0 && actualSpan > 0
                            && Math.abs(actualSpan - expectedSpan) <= tolerance,
                        "成品帧间隔异常 " + i);
                }
                previousInput = pts.get(i);
                previousOutput = actual;
                verify.advance();
            }
            require(verify.getSampleTrackIndex() < 0, "额外视频帧");
        } catch (Throwable failure) {
            pending.delete();
            throw failure;
        } finally {
            verify.release();
        }
    }
    public String run(File file) throws Exception {
        folder.mkdirs();
        space(0);
        File pending = new File(folder, "merge.tmp");
        // A crash after rename, before the queue commit, leaves the verified
        // checkpoints in place. Reassemble them instead of encoding again.
        Files.deleteIfExists(new File(folder, "video.mp4").toPath());
        File ts = new File(folder, "source.tmp");
        ts.delete();
        pending.delete();
        try (EpisodeInput input = new EpisodeInput(file)) {
            String original = input.identity();
            if (input.playlist) {
                space(input.size);
                PlaylistMux.convert(input, ts, control);
                input.normalized = ts;
            }
            scan(input);
            recover();
            long estimate = (long) (bitrate / 8.0 * (pts.get(pts.size() - 1) - pts.get(0)) / 1e6);
            space(Math.max(estimate, 2 * estimate - bytes));
            if (done < pts.size())
                encode(input);
            assemble(input, pending);
            try (EpisodeInput current = new EpisodeInput(file)) {
                require(original.equals(current.identity()), "处理期间源文件发生变化");
            }
            control.pace(done, pts.size(), bytes + pending.length(), "保存");
            require(pending.renameTo(new File(folder, "video.mp4")), "无法保存增强版本");
            return outW + "×" + outH + " · AVC " + String.format(Locale.ROOT, "%.1f Mbps", bitrate / 1e6);
        } finally {
            // merge.tmp may be a complete-but-not-yet-verified export. Retain
            // it across failure; the next retry replaces it from valid .part files.
            if (new File(folder, "video.mp4").isFile())
                pending.delete();
            ts.delete();
        }
    }
}
