package com.example.kazumi;

import static android.opengl.EGL14.*;
import static android.opengl.GLES30.*;

import android.graphics.SurfaceTexture;
import android.opengl.*;
import android.os.Handler;
import android.os.HandlerThread;
import android.view.Surface;
import java.io.*;
import java.util.*;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;

// One decoder image at a time. Intermediate feature maps must retain signed values.
final class AnimeSurface implements AutoCloseable {
    interface Assets {
        String read(String name) throws IOException;
    }
    private final EGLDisplay display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    private EGLContext context = EGL_NO_CONTEXT;
    private EGLSurface window = EGL_NO_SURFACE;
    private final HandlerThread callbacks = new HandlerThread("AnimeFrames");
    private final Semaphore available = new Semaphore(0);
    private final float[] matrix = new float[16];
    private SurfaceTexture texture;
    Surface input;
    private int width, height, external, framebuffer, copy;
    private final List<Pass> passes = new ArrayList<>();
    private static final int OES = GLES11Ext.GL_TEXTURE_EXTERNAL_OES;
    private static final String VERTEX = "#version 300 es\nout highp vec2 uv;\n"
        + "void main(){uv=vec2((gl_VertexID<<1)&2,gl_VertexID&2);gl_Position=vec4(uv*2.-1.,0.,1.);}";
    private static final String HEADER = "precision highp float;\nin highp vec2 uv;\nout vec4 pixel;\n";

    private static int shader(int type, String code) {
        int id = glCreateShader(type);
        glShaderSource(id, code);
        glCompileShader(id);
        int[] ok = new int[1];
        glGetShaderiv(id, GL_COMPILE_STATUS, ok, 0);
        if (ok[0] == 0)
            throw new IllegalStateException(glGetShaderInfoLog(id));
        return id;
    }
    private static int program(String body) {
        int id = glCreateProgram();
        for (int part : new int[] {shader(GL_VERTEX_SHADER, VERTEX),
                 shader(GL_FRAGMENT_SHADER, "#version 300 es\n" + body)}) {
            glAttachShader(id, part);
            glDeleteShader(part);
        }
        glLinkProgram(id);
        int[] ok = new int[1];
        glGetProgramiv(id, GL_LINK_STATUS, ok, 0);
        if (ok[0] == 0)
            throw new IllegalStateException(glGetProgramInfoLog(id));
        return id;
    }
    private int allocate(int target) {
        int[] id = new int[1];
        glGenTextures(1, id, 0);
        glBindTexture(target, id[0]);
        glTexParameteri(target, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(target, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexParameteri(target, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(target, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        if (target == GL_TEXTURE_2D)
            glTexStorage2D(target, 1, GL_RGBA16F, width, height);
        return id[0];
    }

    private static class Pass {
        int program, target;
        final List<Integer> inputs = new ArrayList<>();
    }

    void open(Surface output, int w, int h, int mode, Assets assets) throws IOException {
        width = w;
        height = h;
        int[] tmp = new int[2];
        check(eglInitialize(display, tmp, 0, tmp, 1));
        EGLConfig[] configs = new EGLConfig[1];
        check(eglChooseConfig(display,
                  new int[] {EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_RENDERABLE_TYPE,
                      64, EGL_SURFACE_TYPE, EGL_WINDOW_BIT, 0x3142, 1, EGL_NONE},
                  0, configs, 0, 1, tmp, 0)
            && tmp[0] > 0);
        context = eglCreateContext(display, configs[0], EGL_NO_CONTEXT,
            new int[] {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE}, 0);
        window = eglCreateWindowSurface(display, configs[0], output, new int[] {EGL_NONE}, 0);
        check(eglMakeCurrent(display, window, window, context));
        external = allocate(OES);
        texture = new SurfaceTexture(external);
        callbacks.start();
        texture.setOnFrameAvailableListener(
            t -> available.release(), new Handler(callbacks.getLooper()));
        input = new Surface(texture);
        glGenFramebuffers(1, tmp, 0);
        framebuffer = tmp[0];
        glViewport(0, 0, w, h);
        glDisable(GL_DITHER);
        Pass first = new Pass();
        first.program = program("#extension GL_OES_EGL_image_external_essl3 : require\n" + HEADER
            + "uniform highp samplerExternalOES source; uniform mat4 transform;\n"
            + "void main(){pixel=texture(source,(transform*vec4(uv,0.,1.)).xy);}");
        first.target = copy;
        passes.add(first);
        List<String> hooks = new ArrayList<>();
        String clamp = null;
        if (mode == 2 || mode == 3) {
            String[] stats = assets.read("Anime4K_Clamp_Highlights.glsl").split("//!DESC");
            hooks.add(stats[1]);
            hooks.add(stats[2]);
            clamp = stats[3];
        }
        String[] models = mode == 3 ? new String[] {"VL"}
            : mode == 2 ? new String[] {"M", "S"}
            : mode == 4 ? new String[] {"S"}
            : new String[0];
        for (String model : models) {
            String[] cnn = assets.read("Anime4K_Restore_CNN_" + model + ".glsl").split("//!DESC");
            hooks.addAll(Arrays.asList(cnn).subList(1, cnn.length));
        }
        if (clamp != null)
            hooks.add(clamp);
        copy = hooks.isEmpty() ? 0 : allocate(GL_TEXTURE_2D);
        first.target = copy;
        Map<String, Integer> slots = new HashMap<>();
        slots.put("MAIN", copy);
        ArrayDeque<Integer> pool = new ArrayDeque<>();
        for (int i = 0; i < hooks.size(); i++) {
            Pass pass = new Pass();
            StringBuilder code = new StringBuilder(HEADER);
            String out = "MAIN";
            Set<String> bound = new LinkedHashSet<>();
            String body = hooks.get(i).substring(hooks.get(i).indexOf('\n')).replace("HOOKED", "MAIN");
            for (String line : body.split("\n")) {
                if (line.startsWith("//!BIND "))
                    bound.add(line.substring(8).trim());
                if (line.startsWith("//!SAVE "))
                    out = line.substring(8).trim();
            }
            for (String name : bound) {
                pass.inputs.add(Objects.requireNonNull(slots.get(name)));
                code.append("uniform highp sampler2D ")
                    .append(name)
                    .append(";\n")
                    .append("#define " + name + "_pos uv\n#define " + name + "_tex(p) texture(" + name
                        + ",p)\n")
                    .append("#define " + name + "_texOff(d) texture(" + name + ",uv+(d)/vec2(" + w
                        + ".0,-" + h + ".0))\n");
            }
            pass.program = program(code + body + "\nvoid main(){pixel=hook();}");
            glUseProgram(pass.program);
            int unit = 0;
            for (String name : bound) glUniform1i(glGetUniformLocation(pass.program, name), unit++);
            pass.target = i == hooks.size() - 1 ? 0
                : pool.isEmpty()                ? allocate(GL_TEXTURE_2D)
                                                : pool.remove();
            Integer replaced = slots.put(out, pass.target);
            if (replaced != null)
                pool.add(replaced);
            passes.add(pass);
            // Recycle after the last read, including across the M -> S boundary.
            Iterator<Map.Entry<String, Integer>> it = slots.entrySet().iterator();
            while (it.hasNext()) {
                Map.Entry<String, Integer> e = it.next();
                boolean live = false;
                for (int j = i + 1; j < hooks.size(); j++) {
                    String next = hooks.get(j).replace("HOOKED", "MAIN").replace("\r", "");
                    if (next.contains("//!BIND " + e.getKey() + "\n")) {
                        live = true;
                        break;
                    }
                    if (next.contains("//!SAVE " + e.getKey() + "\n"))
                        break;
                }
                if (!live) {
                    pool.add(e.getValue());
                    it.remove();
                }
            }
        }
        check(glGetError() == GL_NO_ERROR);
    }
    void draw(long pts, int delay) throws InterruptedException {
        if (!available.tryAcquire(5, TimeUnit.SECONDS))
            throw new IllegalStateException("解码帧超时");
        texture.updateTexImage();
        texture.getTransformMatrix(matrix);
        for (Pass p : passes) {
            glBindFramebuffer(GL_FRAMEBUFFER, p.target == 0 ? 0 : framebuffer);
            if (p.target != 0) {
                glFramebufferTexture2D(
                    GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, p.target, 0);
                check(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
            }
            glUseProgram(p.program);
            if (p.inputs.isEmpty()) {
                glActiveTexture(GL_TEXTURE0);
                glBindTexture(OES, external);
                glUniformMatrix4fv(glGetUniformLocation(p.program, "transform"), 1, false, matrix, 0);
            }
            for (int i = 0; i < p.inputs.size(); i++) {
                glActiveTexture(GL_TEXTURE0 + i);
                glBindTexture(GL_TEXTURE_2D, p.inputs.get(i));
            }
            glDrawArrays(GL_TRIANGLES, 0, 3);
        }
        check(glGetError() == GL_NO_ERROR);
        check(EGLExt.eglPresentationTimeANDROID(display, window, pts * 1000));
        check(eglSwapBuffers(display, window));
        if (delay > 0) {
            glFinish();
            Thread.sleep(delay);
        }
    }
    private void check(boolean ok) {
        if (!ok)
            throw new IllegalStateException(
                "GPU 处理失败 EGL " + eglGetError() + " GL " + glGetError());
    }
    public void close() {
        if (input != null)
            input.release();
        if (texture != null)
            texture.release();
        callbacks.quitSafely();
        eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        if (window != EGL_NO_SURFACE)
            eglDestroySurface(display, window);
        if (context != EGL_NO_CONTEXT)
            eglDestroyContext(display, context);
        eglReleaseThread();
        eglTerminate(display);
    }
}
