// The part of the TWAIN protocol CruDoc uses, written from the public TWAIN
// specification. Structures are packed to 2 bytes on Windows; a wrong size
// here makes drivers crash, so the sizes are checked below.
#ifndef CRUDOC_TWAIN_H_
#define CRUDOC_TWAIN_H_

#include <windows.h>

typedef unsigned short TW_UINT16;
typedef unsigned short TW_BOOL;
typedef short TW_INT16;
typedef unsigned long TW_UINT32;
typedef long TW_INT32;

#pragma pack(push, 2)
struct TW_FIX32 { TW_INT16 Whole; TW_UINT16 Frac; };
struct TW_VERSION {
  TW_UINT16 MajorNum, MinorNum, Language, Country;
  char Info[34];
};
struct TW_IDENTITY {
  TW_UINT32 Id;
  TW_VERSION Version;
  TW_UINT16 ProtocolMajor, ProtocolMinor;
  TW_UINT32 SupportedGroups;
  char Manufacturer[34], ProductFamily[34], ProductName[34];
};
struct TW_USERINTERFACE { TW_BOOL ShowUI, ModalUI; HANDLE hParent; };
struct TW_EVENT { void* pEvent; TW_UINT16 TWMessage; };
struct TW_PENDINGXFERS { TW_UINT16 Count; TW_UINT32 EOJ; };
struct TW_STATUS { TW_UINT16 ConditionCode, Data; };
struct TW_CAPABILITY { TW_UINT16 Cap, ConType; HANDLE hContainer; };
struct TW_ONEVALUE { TW_UINT16 ItemType; TW_UINT32 Item; };
struct TW_ENUMERATION {
  TW_UINT16 ItemType;
  TW_UINT32 NumItems, CurrentIndex, DefaultIndex;
  BYTE ItemList[1];
};
struct TW_IMAGEINFO {
  TW_FIX32 XResolution, YResolution;
  TW_INT32 ImageWidth, ImageLength;
  TW_INT16 SamplesPerPixel, BitsPerSample[8], BitsPerPixel;
  TW_BOOL Planar;
  TW_INT16 PixelType;
  TW_UINT16 Compression;
};
// TWAIN 2: how the manager tells the program a picture is ready.
struct TW_CALLBACK { void* CallBackProc; TW_UINT32 RefCon; TW_INT16 Message; };
struct TW_IDENTITY;
typedef TW_UINT16(FAR PASCAL* DSMENTRYPROC)(TW_IDENTITY* origin,
                                            TW_IDENTITY* dest, TW_UINT32 dg,
                                            TW_UINT16 dat, TW_UINT16 msg,
                                            void* data);
// TWAIN 2: the manager's own memory, which pictures then arrive in.
struct TW_ENTRYPOINT {
  TW_UINT32 Size;
  DSMENTRYPROC DSM_Entry;
  HANDLE(PASCAL* DSM_MemAllocate)(TW_UINT32 size);
  void(PASCAL* DSM_MemFree)(HANDLE);
  void*(PASCAL* DSM_MemLock)(HANDLE);
  void(PASCAL* DSM_MemUnlock)(HANDLE);
};
#pragma pack(pop)

static_assert(sizeof(TW_IDENTITY) == 156, "TW_IDENTITY");
static_assert(sizeof(TW_IMAGEINFO) == 42, "TW_IMAGEINFO");
static_assert(sizeof(TW_PENDINGXFERS) == 6, "TW_PENDINGXFERS");
static_assert(sizeof(TW_ONEVALUE) == 6, "TW_ONEVALUE");
static_assert(sizeof(TW_USERINTERFACE) == 4 + sizeof(HANDLE), "TW_USERINTERFACE");
static_assert(sizeof(TW_CALLBACK) == 6 + sizeof(void*), "TW_CALLBACK");
static_assert(sizeof(TW_ENTRYPOINT) == 4 + 5 * sizeof(void*), "TW_ENTRYPOINT");

enum : TW_UINT32 {
  DG_CONTROL = 1,
  DG_IMAGE = 2,
  // Who speaks TWAIN 2: the manager, the program.
  DF_DSM2 = 0x10000000,
  DF_APP2 = 0x20000000,
};
enum : TW_UINT16 {
  DAT_CAPABILITY = 0x0001, DAT_EVENT = 0x0002, DAT_IDENTITY = 0x0003,
  DAT_PARENT = 0x0004, DAT_PENDINGXFERS = 0x0005, DAT_STATUS = 0x0008,
  DAT_USERINTERFACE = 0x0009, DAT_CALLBACK = 0x0010, DAT_IMAGEINFO = 0x0101,
  DAT_IMAGENATIVEXFER = 0x0104, DAT_ENTRYPOINT = 0x0403,

  MSG_NULL = 0x0000, MSG_GET = 0x0001, MSG_GETCURRENT = 0x0002,
  MSG_GETFIRST = 0x0004, MSG_GETNEXT = 0x0005, MSG_SET = 0x0006,
  MSG_RESET = 0x0007, MSG_XFERREADY = 0x0101, MSG_CLOSEDSREQ = 0x0102,
  MSG_CLOSEDSOK = 0x0103, MSG_OPENDSM = 0x0301, MSG_CLOSEDSM = 0x0302,
  MSG_OPENDS = 0x0401, MSG_CLOSEDS = 0x0402, MSG_DISABLEDS = 0x0501,
  MSG_ENABLEDS = 0x0502, MSG_PROCESSEVENT = 0x0601, MSG_ENDXFER = 0x0701,
  MSG_REGISTER_CALLBACK = 0x0902,

  TWRC_SUCCESS = 0, TWRC_FAILURE = 1, TWRC_CHECKSTATUS = 2, TWRC_CANCEL = 3,
  TWRC_DSEVENT = 4, TWRC_NOTDSEVENT = 5, TWRC_XFERDONE = 6, TWRC_ENDOFLIST = 7,

  TWCC_LOWMEMORY = 2, TWCC_NODS = 3, TWCC_MAXCONNECTIONS = 4,
  TWCC_OPERATIONERROR = 5, TWCC_PAPERJAM = 20, TWCC_PAPERDOUBLEFEED = 21,
  TWCC_CHECKDEVICEONLINE = 23, TWCC_INTERLOCK = 24, TWCC_NOMEDIA = 29,

  TWON_ENUMERATION = 4, TWON_ONEVALUE = 5,
  TWTY_INT16 = 1, TWTY_UINT16 = 4, TWTY_BOOL = 6,

  CAP_XFERCOUNT = 0x0001, CAP_DEVICEONLINE = 0x100f, ICAP_PIXELFLAVOR = 0x111f,
  TWPT_GRAY = 1, TWPF_VANILLA = 1,
};

#endif  // CRUDOC_TWAIN_H_
