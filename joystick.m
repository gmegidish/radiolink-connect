#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#include <stdio.h>

static NSUUID *kTargetUUID;
static CBUUID *kServiceUUID;
static CBUUID *kCharUUID;

@interface JoystickReader : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property CBCentralManager *central;
@property CBPeripheral *peripheral;
@end

@implementation JoystickReader

- (instancetype)init {
	self = [super init];
	kTargetUUID = [[NSUUID alloc] initWithUUIDString:@"7B12402F-E6D8-7E39-A041-29EDF168E33E"];
	kServiceUUID = [CBUUID UUIDWithString:@"FFE0"];
	kCharUUID = [CBUUID UUIDWithString:@"FFE4"];
	_central = [[CBCentralManager alloc] initWithDelegate:self queue:nil];
	return self;
}

- (void)connectIfKnown {
	/* try to retrieve an already-known peripheral first */
	NSArray *known = [_central retrievePeripheralsWithIdentifiers:@[kTargetUUID]];
	if (known.count > 0) {
		CBPeripheral *p = known[0];
		fprintf(stderr, "Found cached RadioLink, connecting...\n");
		_peripheral = p;
		[_central connectPeripheral:p options:nil];
		return;
	}
	fprintf(stderr, "Scanning for RadioLink...\n");
	[_central scanForPeripheralsWithServices:nil
	                                 options:@{CBCentralManagerScanOptionAllowDuplicatesKey: @NO}];
}

- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
	if (central.state == CBManagerStatePoweredOn) {
		[self connectIfKnown];
	}
}

- (void)centralManager:(CBCentralManager *)central
  didDiscoverPeripheral:(CBPeripheral *)peripheral
      advertisementData:(NSDictionary *)ad
                   RSSI:(NSNumber *)RSSI {
	if ([peripheral.identifier isEqual:kTargetUUID] ||
	    (peripheral.name && [peripheral.name containsString:@"RadioLink"])) {
		fprintf(stderr, "Found RadioLink (%s), connecting...\n",
		        peripheral.name.UTF8String ?: "unnamed");
		_peripheral = peripheral;
		[central stopScan];
		[central connectPeripheral:peripheral options:nil];
	}
}

- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)peripheral {
	fprintf(stderr, "Connected! Subscribing to channel data...\n");
	peripheral.delegate = self;
	[peripheral discoverServices:@[kServiceUUID]];
}

- (void)centralManager:(CBCentralManager *)central
    didDisconnectPeripheral:(CBPeripheral *)peripheral
                      error:(NSError *)error {
	fprintf(stderr, "Disconnected, reconnecting...\n");
	[central connectPeripheral:peripheral options:nil];
}

- (void)peripheral:(CBPeripheral *)peripheral didDiscoverServices:(NSError *)error {
	for (CBService *s in peripheral.services)
		[peripheral discoverCharacteristics:@[kCharUUID] forService:s];
}

- (void)peripheral:(CBPeripheral *)peripheral
    didDiscoverCharacteristicsForService:(CBService *)service
                                   error:(NSError *)error {
	for (CBCharacteristic *c in service.characteristics) {
		if ([c.UUID isEqual:kCharUUID]) {
			[peripheral setNotifyValue:YES forCharacteristic:c];
			fprintf(stderr, "Listening for joystick data...\n");
		}
	}
}

- (void)peripheral:(CBPeripheral *)peripheral
    didUpdateValueForCharacteristic:(CBCharacteristic *)characteristic
                              error:(NSError *)error {
	NSData *data = characteristic.value;
	if (!data || data.length < 4) return;

	const uint8_t *b = data.bytes;
	NSUInteger len = data.length;

	/* only process channel-data packets: fe 0c 55 ... fe */
	if (b[0] != 0xfe || b[len-1] != 0xfe) return;
	uint8_t type = b[2];
	if (type != 0x55) return;

	/* bytes 3..len-2 are channel values */
	int nch = (int)(len - 4);
	if (nch < 1) return;

	printf("\r");
	for (int i = 0; i < nch; i++)
		printf("CH%d:%3d  ", i + 1, b[3 + i]);
	fflush(stdout);
}

@end

int main(void) {
	setbuf(stdout, NULL);
	JoystickReader *reader = [[JoystickReader alloc] init];
	(void)reader;
	[[NSRunLoop mainRunLoop] run];
	return 0;
}
