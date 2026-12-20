/* v4l2copy: copy YUYV frames from a V4L2 capture device to a v4l2loopback output device.
 *  Lazy: only stream the source while something is reading the loopback (readers_active control);
 *  after <idle> seconds with no reader, stop streaming the source (camera LED/power off).
 *
 * usage: v4l2copy <src> <dst> <width> <height> [idle_seconds]
 *   e.g. v4l2copy /dev/video0 /dev/video64 640 480 2
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <linux/videodev2.h>

/* v4l2loopback's read-only "readers_active" control: 1 while a capture stream holds the device */
#define LOOPBACK_CID_READERS ((V4L2_CID_USER_BASE | 0xf000) + 4)

static volatile int stop_flag = 0;
static void on_sig(int s) { (void)s; stop_flag = 1; }

struct buf { void *start; size_t length; };

struct src {
    const char *path;
    int W, H;
    int fd;
    struct buf bufs[8];
    unsigned n;
    int streaming;
};

static int readers_active(int fd)
{
    struct v4l2_control c;
    memset(&c, 0, sizeof(c));
    c.id = LOOPBACK_CID_READERS;
    if (ioctl(fd, VIDIOC_G_CTRL, &c) < 0)
        return -1;   /* control missing: assume someone is there (always stream, old behaviour) */
    return c.value;
}

static int start_src(struct src *s)
{
    s->fd = open(s->path, O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (s->fd < 0) { perror("open src"); return -1; }

    struct v4l2_format fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    fmt.fmt.pix.width = s->W;
    fmt.fmt.pix.height = s->H;
    fmt.fmt.pix.pixelformat = V4L2_PIX_FMT_YUYV;
    fmt.fmt.pix.field = V4L2_FIELD_NONE;
    if (ioctl(s->fd, VIDIOC_S_FMT, &fmt) < 0) { perror("S_FMT src"); goto fail; }
    if (fmt.fmt.pix.width != s->W || fmt.fmt.pix.height != s->H ||
        fmt.fmt.pix.pixelformat != V4L2_PIX_FMT_YUYV) {
        fprintf(stderr, "src format mismatch\n");
        goto fail;
    }

    struct v4l2_requestbuffers req;
    memset(&req, 0, sizeof(req));
    req.count = 4;
    req.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    req.memory = V4L2_MEMORY_MMAP;
    if (ioctl(s->fd, VIDIOC_REQBUFS, &req) < 0) { perror("REQBUFS src"); goto fail; }
    if (req.count < 1) { fprintf(stderr, "no src buffers\n"); goto fail; }
    if (req.count > 8) req.count = 8;
    s->n = req.count;

    for (unsigned i = 0; i < s->n; i++) {
        struct v4l2_buffer b;
        memset(&b, 0, sizeof(b));
        b.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
        b.memory = V4L2_MEMORY_MMAP;
        b.index = i;
        if (ioctl(s->fd, VIDIOC_QUERYBUF, &b) < 0) { perror("QUERYBUF"); goto fail; }
        s->bufs[i].length = b.length;
        s->bufs[i].start = mmap(NULL, b.length, PROT_READ | PROT_WRITE, MAP_SHARED, s->fd, b.m.offset);
        if (s->bufs[i].start == MAP_FAILED) { perror("mmap"); goto fail; }
        if (ioctl(s->fd, VIDIOC_QBUF, &b) < 0) { perror("QBUF"); goto fail; }
    }

    int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    if (ioctl(s->fd, VIDIOC_STREAMON, &type) < 0) { perror("STREAMON src"); goto fail; }
    s->streaming = 1;
    fprintf(stderr, "v4l2copy: src streaming on\n");
    return 0;

fail:
    if (s->fd >= 0) { close(s->fd); s->fd = -1; }
    return -1;
}

static void stop_src(struct src *s)
{
    if (s->fd < 0) return;
    if (s->streaming) {
        int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
        ioctl(s->fd, VIDIOC_STREAMOFF, &type);
        s->streaming = 0;
    }
    for (unsigned i = 0; i < s->n; i++) {
        if (s->bufs[i].start && s->bufs[i].start != MAP_FAILED)
            munmap(s->bufs[i].start, s->bufs[i].length);
        s->bufs[i].start = NULL;
        s->bufs[i].length = 0;
    }
    s->n = 0;
    close(s->fd);
    s->fd = -1;
    fprintf(stderr, "v4l2copy: src stopped (idle)\n");
}

int main(int argc, char **argv)
{
    if (argc < 5) {
        fprintf(stderr, "usage: %s <src> <dst> <width> <height> [idle_seconds]\n", argv[0]);
        return 1;
    }
    struct src s;
    memset(&s, 0, sizeof(s));
    s.path = argv[1];
    s.fd = -1;
    s.W = atoi(argv[3]);
    s.H = atoi(argv[4]);
    double idle_s = (argc > 5) ? atof(argv[5]) : 2.0;
    const char *dst = argv[2];
    size_t frame_bytes = (size_t)s.W * s.H * 2;

    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    int fd_out = open(dst, O_RDWR | O_CLOEXEC);
    if (fd_out < 0) { perror("open dst"); return 1; }

    struct v4l2_format ofmt;
    memset(&ofmt, 0, sizeof(ofmt));
    ofmt.type = V4L2_BUF_TYPE_VIDEO_OUTPUT;
    ofmt.fmt.pix.width = s.W;
    ofmt.fmt.pix.height = s.H;
    ofmt.fmt.pix.pixelformat = V4L2_PIX_FMT_YUYV;
    ofmt.fmt.pix.field = V4L2_FIELD_NONE;
    ofmt.fmt.pix.bytesperline = s.W * 2;
    ofmt.fmt.pix.sizeimage = frame_bytes;
    ofmt.fmt.pix.colorspace = V4L2_COLORSPACE_SRGB;
    if (ioctl(fd_out, VIDIOC_S_FMT, &ofmt) < 0) { perror("S_FMT dst"); return 1; }

    unsigned long frames = 0, errors = 0;
    double idle_acc = 0;

    while (!stop_flag) {
        int r = readers_active(fd_out);
        if (r != 0) {   /* a consumer is streaming (or control missing: -1) */
            idle_acc = 0;
            if (!s.streaming) {
                if (start_src(&s) < 0) { usleep(200000); continue; }
            }
            struct pollfd pfd = { .fd = s.fd, .events = POLLIN };
            int pr = poll(&pfd, 1, 200);
            if (pr > 0 && (pfd.revents & POLLIN)) {
                struct v4l2_buffer b;
                memset(&b, 0, sizeof(b));
                b.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
                b.memory = V4L2_MEMORY_MMAP;
                if (ioctl(s.fd, VIDIOC_DQBUF, &b) < 0) {
                    if (errno != EAGAIN && errno != EINTR) { perror("DQBUF"); }
                } else {
                    size_t n = b.bytesused;
                    if (n > s.bufs[b.index].length) n = s.bufs[b.index].length;
                    if (n == frame_bytes) {
                        ssize_t w = write(fd_out, s.bufs[b.index].start, frame_bytes);
                        if (w != (ssize_t)frame_bytes) {
                            errors++;
                            if (errors <= 5) perror("write dst");
                        } else {
                            frames++;
                        }
                    }
                    if (ioctl(s.fd, VIDIOC_QBUF, &b) < 0) { perror("QBUF2"); }
                }
            }
        } else {   /* no consumer */
            if (s.streaming) {
                idle_acc += 0.2;
                if (idle_acc >= idle_s)
                    stop_src(&s);
            }
            usleep(200000);
        }
    }

    stop_src(&s);
    close(fd_out);
    fprintf(stderr, "v4l2copy: exit after %lu frames, %lu errors\n", frames, errors);
    return 0;
}
