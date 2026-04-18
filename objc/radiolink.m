#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#import <CommonCrypto/CommonCryptor.h>
#include <stdio.h>

/* ---- AES decryptor (RadioLink protocol) ---- */

static void aes_decrypt(const uint8_t deviceKey[8], uint32_t *counter,
                        uint8_t *data, int len)
{
	/* base key: "1234567890123456" */
	uint8_t key[16] = {0x31,0x32,0x33,0x34,0x35,0x36,0x37,0x38,
	                   0x39,0x30,0x31,0x32,0x33,0x34,0x35,0x36};
	uint8_t blk[16] = {0x5A,0x31,0x00,0x00,0x00,0x00,0x36,0x37,
	                   0x38,0x39,0x30,0x31,0x32,0x33,0x00,0x01};

	/* shuffle device key into key and IV block */
	key[0]  = deviceKey[0];
	key[5]  = deviceKey[1];
	key[10] = deviceKey[2];
	key[15] = deviceKey[3];
	blk[7]  = deviceKey[4];
	blk[9]  = deviceKey[5];
	blk[11] = deviceKey[6];
	blk[13] = deviceKey[7];

	/* counter into IV */
	uint32_t c = *counter;
	blk[2] = (c >> 24) & 0xFF;
	blk[3] = (c >> 16) & 0xFF;
	blk[4] = (c >> 8) & 0xFF;
	blk[5] = c & 0xFF;
	(*counter)++;

	/* type = 0x5A for device-to-phone */
	blk[0] = 0x5A;

	/* decrypt each 16-byte block (CTR mode via ECB) */
	for (int b = 0; b < (len + 15) / 16; b++) {
		blk[15] = b + 1;
		uint8_t ks[16];
		size_t out = 0;
		CCCrypt(kCCEncrypt, kCCAlgorithmAES128, kCCOptionECBMode,
		        key, 16, NULL, blk, 16, ks, 16, &out);
		int start = b * 16;
		int end = start + 16;
		if (end > len) end = len;
		for (int i = start; i < end; i++)
			data[i] ^= ks[i - start];
	}
}

/* ---- BLE reader ---- */

static NSUUID *kTargetUUID;

@interface JoystickReader : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate> {
	uint8_t deviceKey[8];
	uint32_t aesCounter;
	int initPhase; /* 0=not started, 1..6=steps, 7=done */
}
@property CBCentralManager *central;
@property CBPeripheral *peripheral;
@property CBCharacteristic *ffe4;
@property CBCharacteristic *ffeb;
@property CBCharacteristic *ff9a;
@property BOOL aesActive;
@end

@implementation JoystickReader

- (instancetype)init {
	self = [super init];
	kTargetUUID = [[NSUUID alloc] initWithUUIDString:@"7B12402F-E6D8-7E39-A041-29EDF168E33E"];
	_central = [[CBCentralManager alloc] initWithDelegate:self queue:nil];
	initPhase = 0;
	return self;
}

- (void)centralManagerDidUpdateState:(CBCentralManager *)c {
	if (c.state == CBManagerStatePoweredOn) {
		NSArray *known = [c retrievePeripheralsWithIdentifiers:@[kTargetUUID]];
		if (known.count > 0) {
			_peripheral = known[0];
			[c connectPeripheral:_peripheral options:nil];
		} else {
			[c scanForPeripheralsWithServices:nil options:nil];
		}
	}
}

- (void)centralManager:(CBCentralManager *)c didDiscoverPeripheral:(CBPeripheral *)p
      advertisementData:(NSDictionary *)ad RSSI:(NSNumber *)r {
	if ([p.identifier isEqual:kTargetUUID] || [p.name containsString:@"RadioLink"]) {
		_peripheral = p; [c stopScan]; [c connectPeripheral:p options:nil];
	}
}

- (void)centralManager:(CBCentralManager *)c didConnectPeripheral:(CBPeripheral *)p {
	fprintf(stderr, "Connected\n");
	p.delegate = self;
	initPhase = 0;
	_aesActive = NO;
	[p discoverServices:@[
		[CBUUID UUIDWithString:@"FFE0"],
		[CBUUID UUIDWithString:@"FFEA"],
		[CBUUID UUIDWithString:@"FF90"]
	]];
}

- (void)centralManager:(CBCentralManager *)c didDisconnectPeripheral:(CBPeripheral *)p error:(NSError *)e {
	fprintf(stderr, "Disconnected\n");
	initPhase = 0; _aesActive = NO;
	[c connectPeripheral:p options:nil];
}

- (void)peripheral:(CBPeripheral *)p didDiscoverServices:(NSError *)e {
	for (CBService *s in p.services)
		[p discoverCharacteristics:nil forService:s];
}

- (void)peripheral:(CBPeripheral *)p didDiscoverCharacteristicsForService:(CBService *)s error:(NSError *)e {
	for (CBCharacteristic *c in s.characteristics) {
		NSString *u = c.UUID.UUIDString;
		if ([u isEqualToString:@"FFE4"]) _ffe4 = c;
		else if ([u isEqualToString:@"FFEB"]) _ffeb = c;
		else if ([u isEqualToString:@"FF9A"]) _ff9a = c;
	}
	/* start init once all 3 chars are found */
	if (_ffe4 && _ffeb && _ff9a && initPhase == 0) {
		initPhase = 1;
		[self step1];
	}
}

- (void)step1 {
	fprintf(stderr, "1/5 subscribe FFE4\n");
	[_peripheral setNotifyValue:YES forCharacteristic:_ffe4];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300*NSEC_PER_MSEC),
		dispatch_get_main_queue(), ^{ [self step2]; });
}

- (void)step2 {
	fprintf(stderr, "2/5 subscribe FFEB\n");
	[_peripheral setNotifyValue:YES forCharacteristic:_ffeb];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300*NSEC_PER_MSEC),
		dispatch_get_main_queue(), ^{ [self step3]; });
}

- (void)step3 {
	fprintf(stderr, "3/5 subscribe FF9A\n");
	[_peripheral setNotifyValue:YES forCharacteristic:_ff9a];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500*NSEC_PER_MSEC),
		dispatch_get_main_queue(), ^{ [self step4]; });
}

- (void)step4 {
	/* generate 8 random bytes + checksum */
	uint8_t k[9];
	uint8_t sum = 0;
	for (int i = 0; i < 8; i++) { k[i] = arc4random_uniform(256); sum += k[i]; }
	k[8] = sum;

	fprintf(stderr, "4/5 send AES key:");
	for (int i = 0; i < 9; i++) fprintf(stderr, " %02x", k[i]);
	fprintf(stderr, "\n");

	NSData *d = [NSData dataWithBytes:k length:9];
	[_peripheral writeValue:d forCharacteristic:_ff9a type:CBCharacteristicWriteWithResponse];

	fprintf(stderr, "5/5 waiting for device key...\n");
}

- (void)peripheral:(CBPeripheral *)p didUpdateValueForCharacteristic:(CBCharacteristic *)c
             error:(NSError *)e {
	NSData *data = c.value;
	if (!data || data.length < 1) return;
	const uint8_t *b = data.bytes;
	NSUInteger len = data.length;

	/* FF9A: AES key from device */
	if ([c.UUID.UUIDString isEqualToString:@"FF9A"]) {
		if (len == 9) {
			uint8_t sum = 0;
			for (int i = 0; i < 8; i++) sum += b[i];
			if (sum == b[8]) {
				memcpy(deviceKey, b, 8);
				aesCounter = 0;
				_aesActive = YES;
				fprintf(stderr, "AES handshake OK! Decrypting live data...\n");
			} else {
				fprintf(stderr, "AES checksum mismatch\n");
			}
		} else if (len == 3) {
			fprintf(stderr, "Device sent AES OFF\n");
			_aesActive = NO;
		} else {
			fprintf(stderr, "[FF9A] len=%lu\n", (unsigned long)len);
		}
		return;
	}

	/* FFEB */
	if ([c.UUID.UUIDString isEqualToString:@"FFEB"]) return;

	/* FFE4 */
	if (len < 2) return;

	uint8_t buf[64];
	if (len > sizeof(buf)) return;
	memcpy(buf, b, len);

	if (_aesActive)
		aes_decrypt(deviceKey, &aesCounter, buf, (int)len);

	if (buf[0] != 0xfe) return;

	/* 0x18: live channel values */
	if (buf[1] == 0x18 && len >= 18) {
		printf("\r");
		for (int i = 0; i < 8; i++) {
			int v = (buf[2+i*2] << 8) | buf[3+i*2];
			printf("CH%d:%4d  ", i+1, v);
		}
		fflush(stdout);
		return;
	}

	/* 0x17: basic channel data */
	if (buf[1] == 0x17 && len >= 18) {
		printf("\r");
		for (int i = 0; i < 8; i++) {
			int v = (buf[2+i*2] << 8) | buf[3+i*2];
			printf("CH%d:%4d  ", i+1, v);
		}
		fflush(stdout);
		return;
	}

	/* 0x19: telemetry — skip */
	if (buf[1] == 0x19) return;

	/* config dump — skip */
	if (buf[1] == 0x0c) return;

	/* unknown — debug */
	fprintf(stderr, "[0x%02x] len=%lu:", buf[1], (unsigned long)len);
	for (NSUInteger i = 0; i < len; i++) fprintf(stderr, " %02x", buf[i]);
	fprintf(stderr, "\n");
}

@end

int main(void) {
	setbuf(stdout, NULL);
	JoystickReader *r = [[JoystickReader alloc] init];
	(void)r;
	[[NSRunLoop mainRunLoop] run];
}
