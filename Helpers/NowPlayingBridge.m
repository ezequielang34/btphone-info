// Ponte para ler a mídia em reprodução ("Tocando agora") do macOS.
//
// Desde o macOS 15.4 o framework privado MediaRemote só responde a processos da
// Apple; para apps comuns ele devolve tudo vazio. O /usr/bin/perl do sistema é
// um desses processos, então o BTPhone Info executa o perl, que carrega esta
// biblioteca e chama npb_stream(). Ela acompanha as mudanças e escreve uma linha
// JSON por estado na saída padrão, que o app lê. Nada é gravado em disco, nada
// sai do Mac, e o processo termina sozinho quando o app fecha.
//
// Compilado pelo build.sh e colocado em Contents/Frameworks.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <unistd.h>

typedef void (*MRRegister)(dispatch_queue_t);
typedef void (*MRGetInfo)(dispatch_queue_t, void (^)(NSDictionary *));
typedef void (*MRGetClient)(dispatch_queue_t, void (^)(id));
typedef NSString *(*MRBundleOf)(id);
typedef void (*MRIsPlaying)(dispatch_queue_t, void (^)(BOOL));

static MRGetInfo getInfo;
static MRGetClient getClient;
static MRBundleOf bundleOf, parentOf;
static MRIsPlaying isPlaying;
static NSString *lastArtworkKey;
static BOOL pending;

static void emit(void) {
    pending = NO;
    dispatch_queue_t q = dispatch_get_main_queue();
    getClient(q, ^(id client) {
        NSString *bundle = client ? bundleOf(client) : nil;
        NSString *parent = client && parentOf ? parentOf(client) : nil;
        isPlaying(q, ^(BOOL playing) {
            getInfo(q, ^(NSDictionary *info) {
                NSMutableDictionary *out = [NSMutableDictionary dictionary];
                out[@"bundle"] = bundle ?: @"";
                out[@"parent"] = parent ?: @"";
                out[@"playing"] = @(playing);
                out[@"title"] = [info[@"kMRMediaRemoteNowPlayingInfoTitle"] description] ?: @"";
                out[@"artist"] = [info[@"kMRMediaRemoteNowPlayingInfoArtist"] description] ?: @"";
                out[@"album"] = [info[@"kMRMediaRemoteNowPlayingInfoAlbum"] description] ?: @"";
                NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
                if ([art isKindOfClass:[NSData class]] && art.length > 0) {
                    NSString *key = [info[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"] description]
                        ?: [NSString stringWithFormat:@"%lu-%lu", (unsigned long)art.length, (unsigned long)art.hash];
                    out[@"artworkKey"] = key;
                    // A capa só vai quando muda, para não repetir centenas de KB a cada linha.
                    if (![key isEqualToString:lastArtworkKey]) {
                        out[@"artwork"] = [art base64EncodedStringWithOptions:0];
                        lastArtworkKey = key;
                    }
                }
                NSData *json = [NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
                if (json) {
                    fwrite(json.bytes, 1, json.length, stdout);
                    fputc('\n', stdout);
                    if (fflush(stdout) != 0) exit(0);   // o app fechou o outro lado
                }
            });
        });
    });
}

/// Várias notificações chegam juntas numa troca de faixa: junta tudo numa só leitura.
static void schedule(void) {
    if (pending) return;
    pending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ emit(); });
}

void npb_stream(void) {
    void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!mr) exit(2);
    MRRegister reg = (MRRegister)dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications");
    getInfo = (MRGetInfo)dlsym(mr, "MRMediaRemoteGetNowPlayingInfo");
    getClient = (MRGetClient)dlsym(mr, "MRMediaRemoteGetNowPlayingClient");
    bundleOf = (MRBundleOf)dlsym(mr, "MRNowPlayingClientGetBundleIdentifier");
    parentOf = (MRBundleOf)dlsym(mr, "MRNowPlayingClientGetParentAppBundleIdentifier");
    isPlaying = (MRIsPlaying)dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    if (!reg || !getInfo || !getClient || !bundleOf || !isPlaying) exit(3);

    // Termina junto com o app: quando o pai morre ou fecha a entrada padrão.
    pid_t parentPID = getppid();
    dispatch_source_t death = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, parentPID, DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    dispatch_source_set_event_handler(death, ^{ exit(0); });
    dispatch_resume(death);
    dispatch_source_t input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(input, ^{
        char buf[64];
        if (read(STDIN_FILENO, buf, sizeof buf) <= 0) exit(0);
    });
    dispatch_resume(input);

    reg(dispatch_get_main_queue());
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingPlaybackQueueChangedNotification"]) {
        [nc addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
            dispatch_async(dispatch_get_main_queue(), ^{ schedule(); });
        }];
    }
    emit();
    CFRunLoopRun();
}
