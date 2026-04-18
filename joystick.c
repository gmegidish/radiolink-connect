#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <termios.h>

#define SERIAL_PORT "/dev/cu.usbserial-10"
#define BAUD_RATE B115200
#define BUF_SIZE 256

int main(void)
{
	int fd = open(SERIAL_PORT, O_RDONLY | O_NOCTTY);
	if (fd < 0) {
		perror("open");
		return 1;
	}

	struct termios tty;
	if (tcgetattr(fd, &tty) != 0) {
		perror("tcgetattr");
		close(fd);
		return 1;
	}

	cfsetispeed(&tty, BAUD_RATE);
	cfsetospeed(&tty, BAUD_RATE);

	tty.c_cflag = (tty.c_cflag & ~CSIZE) | CS8; /* 8-bit chars */
	tty.c_cflag &= ~(PARENB | CSTOPB);           /* no parity, 1 stop bit */
	tty.c_cflag |= CLOCAL | CREAD;               /* local, enable rx */
	tty.c_iflag &= ~(IXON | IXOFF | IXANY);      /* no sw flow control */
	tty.c_iflag &= ~(ICRNL | INLCR);             /* don't translate CR/NL */
	tty.c_lflag = 0;                              /* raw input */
	tty.c_oflag = 0;                              /* raw output */
	tty.c_cc[VMIN]  = 1;                          /* block until 1 byte */
	tty.c_cc[VTIME] = 0;

	if (tcsetattr(fd, TCSANOW, &tty) != 0) {
		perror("tcsetattr");
		close(fd);
		return 1;
	}

	char line[BUF_SIZE];
	int pos = 0;

	for (;;) {
		char c;
		ssize_t n = read(fd, &c, 1);
		if (n <= 0)
			break;

		if (c == '\n' || c == '\r') {
			if (pos > 0) {
				line[pos] = '\0';
				printf("\r%-40s", line);
				fflush(stdout);
				pos = 0;
			}
		} else if (pos < BUF_SIZE - 1) {
			line[pos++] = c;
		}
	}

	close(fd);
	return 0;
}
