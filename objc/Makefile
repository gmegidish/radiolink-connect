CC = cc
FRAMEWORKS = -framework Foundation -framework CoreBluetooth
CFLAGS = -fobjc-arc -Wall

radiolink: radiolink.m
	$(CC) $(CFLAGS) -o $@ $< $(FRAMEWORKS)

clean:
	rm -f radiolink

.PHONY: clean
