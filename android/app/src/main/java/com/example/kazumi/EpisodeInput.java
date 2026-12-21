package com.example.kazumi;

import android.media.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.*;

// Seekable view of the downloader's local TS playlist. Only compressed packets are spooled.
final class EpisodeInput extends MediaDataSource {
    final File file;
    final ArrayList<File> parts = new ArrayList<>();
    final ArrayList<Long> offsets = new ArrayList<>();
    final long size;
    final boolean playlist;
    long duration;
    File normalized;
    private RandomAccessFile current;
    private int partIndex = -1;

    EpisodeInput(File file) throws IOException {
        this.file = file;
        playlist = file.getName().endsWith(".m3u8");
        if (playlist) {
            for (String line : Files.readAllLines(file.toPath())) {
                if (line.startsWith("#EXT-X-KEY:") && !line.contains("METHOD=NONE"))
                    throw new IOException("暂不支持带密钥的分片");
                if (line.startsWith("#EXTINF:"))
                    duration += Math.round(Double.parseDouble(line.substring(8).split(",")[0]) * 1e6);
                if (line.isEmpty() || line.startsWith("#"))
                    continue;
                if (!line.matches("seg_[0-9]+\\.ts"))
                    throw new IOException("本地分片路径无效");
                parts.add(new File(file.getParentFile(), line));
            }
        } else
            parts.add(file);
        long total = 0;
        for (File part : parts) {
            if (!part.isFile() || part.length() == 0)
                throw new IOException("源视频不完整");
            offsets.add(total);
            total += part.length();
        }
        size = total;
        if (total == 0)
            throw new IOException("找不到视频");
    }

    String identity() throws Exception {
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        if (playlist)
            digest.update(Files.readAllBytes(file.toPath()));
        for (File part : parts) {
            digest.update(
                (part.getCanonicalPath() + ":" + part.length() + ":" + part.lastModified() + "\n")
                    .getBytes(StandardCharsets.UTF_8));
        }
        // FUSE timestamps can be coarse. Sample content at multiple locations too.
        byte[] block = new byte[16384];
        for (long pos : new long[] {0, size / 2, Math.max(0, size - block.length)}) {
            int n = readAt(pos, block, 0, block.length);
            if (n <= 0)
                throw new EOFException();
            digest.update(block, 0, n);
        }
        close();
        return android.util.Base64.encodeToString(digest.digest(), android.util.Base64.NO_WRAP);
    }
    PlaylistMux index;
    Reader open() throws IOException {
        return new Reader();
    }
    final class Reader {
        final MediaExtractor ex;
        final RandomAccessFile spool;
        final Set<Integer> selected = new HashSet<>();
        int cursor;
        Reader() throws IOException {
            ex = playlist ? null : new MediaExtractor();
            spool = playlist ? new RandomAccessFile(normalized, "r") : null;
            if (ex != null)
                try {
                    ex.setDataSource(file.getPath());
                } catch (IOException e) {
                    ex.release();
                    throw e;
                }
        }
        int getTrackCount() {
            return playlist ? index.formats.size() : ex.getTrackCount();
        }
        MediaFormat getTrackFormat(int i) {
            return playlist ? index.formats.get(i) : ex.getTrackFormat(i);
        }
        void selectTrack(int i) {
            if (playlist)
                selected.add(i);
            else
                ex.selectTrack(i);
        }
        void seekTo(long t, int mode) {
            if (!playlist) {
                ex.seekTo(t, mode);
                return;
            }
            for (int i = 0; i < index.samples.size(); i++) {
                PlaylistMux.Sample s = index.samples.get(i);
                if (selected.contains(s.track) && s.key && s.pts - index.origin <= t)
                    cursor = i;
            }
        }
        int getSampleTrackIndex() {
            if (!playlist)
                return ex.getSampleTrackIndex();
            while (cursor < index.samples.size()) {
                int i = index.samples.get(cursor).track;
                if (selected.contains(i))
                    return i;
                cursor++;
            }
            return -1;
        }
        long getSampleTime() {
            return playlist ? index.samples.get(cursor).pts - index.origin : ex.getSampleTime();
        }
        int readSampleData(java.nio.ByteBuffer b, int offset) throws IOException {
            if (!playlist)
                return ex.readSampleData(b, offset);
            if (getSampleTrackIndex() < 0)
                return -1;
            PlaylistMux.Sample sample = index.samples.get(cursor);
            b.clear();
            b.position(offset);
            b.limit(offset + sample.size);
            spool.seek(sample.position);
            while (b.hasRemaining())
                if (spool.getChannel().read(b) <= 0)
                    throw new EOFException();
            b.flip();
            return sample.size;
        }
        void advance() {
            if (playlist)
                cursor++;
            else
                ex.advance();
        }
        void release() throws IOException {
            if (playlist)
                spool.close();
            else
                ex.release();
        }
    }
    public long getSize() {
        return size;
    }
    public synchronized int readAt(long pos, byte[] data, int off, int len) throws IOException {
        if (pos >= size)
            return -1;
        int n = 0;
        while (len > 0 && pos < size) {
            int i = Collections.binarySearch(offsets, pos);
            if (i < 0)
                i = -i - 2;
            if (i != partIndex || current == null) {
                close();
                current = new RandomAccessFile(parts.get(i), "r");
                partIndex = i;
            }
            current.seek(pos - offsets.get(i));
            int count = current.read(data, off + n, len);
            if (count <= 0)
                throw new EOFException();
            pos += count;
            n += count;
            len -= count;
        }
        return n;
    }
    public synchronized void close() throws IOException {
        if (current != null)
            current.close();
        current = null;
    }
}
