CC = cc
FRAMEWORKS = -framework Foundation -framework CoreBluetooth
CFLAGS = -fobjc-arc -Wall

joystick_ble: joystick.m
	$(CC) $(CFLAGS) -o $@ $< $(FRAMEWORKS)

clean:
	rm -f joystick_ble

.PHONY: clean
