#pragma once

#ifndef HP_NET_SDK_H
#define HP_NET_SDK_H
#include "INS_ErrorCode.h"
#include "OpenNetStreamError.h"

#ifndef _WINDOWS_
#if (defined(_WIN32) || defined(_WIN64))
#include <winsock2.h>
#include <windows.h>    
#endif
#endif

#if (defined(_WIN32) || defined(_WIN64))
#ifdef HP_EXPORTS
#define HP_DECLARE extern "C" __declspec(dllexport)
#else 
#define HP_DECLARE extern "C" __declspec(dllimport)
#endif
#endif

#define HP_DECLARE_API __stdcall

#ifdef OS_WINDOWS
#define CALLBACK    __stdcall
#else
#define CALLBACK
#endif

#define    MAX_DOMAIN_LEN    1024
#define    ARC_ID_LEN        64
#define    ARC_KEY_LEN       64
#define    AK_LEN        64
#define    SK_LEN       64
#define    MAX_SAFEKEY_LEN   64
#define    MAX_TIME_LEN      24
#define    MAX_SERIAL_LEN    16
#define    STREAM_HEAD_LEN   40
#define    MAX_TOKEN_LEN     256
#define     HP_MAX_PATH 260


#define LAP026301	301
#define LAP026302	302
#define LAP026303	303
#define LAP026304	304
#define LAP026305	305
#define LAP026306	306
#define LAP026307	307
#define LAP026308	308
#define LAP026309	309
#define LAP026310	310
#define LAP026311	311
#define LAP026312	312
#define LAP026313	313
#define LAP026314	314
#define LAP026315	315
#define LAP026316	316
#define LAP026317	317
#define LAP026318	318
#define LAP026319	319
#define LAP026320	320
#define LAP026321	321
#define LAP026322	322
#define LAP026323	323
#define LAP026324	324
#define LAP026325	325
#define LAP026326	326
#define LAP026327	327
#define LAP026328	328
#define LAP026329	329
#define LAP026330	330
#define LAP026331	331
#define LAP026332	332
#define LAP026333	333
#define LAP026334	334
#define LAP026335	335
#define LAP026336	336

#define LAP033005   33005
#define LAP034000   34000
#define LAP034001   34001
#define LAP034002   34002
#define LAP035001   35001

#define LAP000001   "LAP000001"
#define LAP000002   "LAP000002"
#define LAP000006   "LAP000006"
#define LAP001004   "LAP001004"
#define LAP020012   "LAP020012"

typedef void (CALLBACK *PreviewCallBack)(int iRealPlayHandle, int iType, int iSubType, char* const pData, int iLen, void* pUser);
typedef void (CALLBACK *PlayBackCallBack)(int iPlayBackHandle, int iType, int iSubType, char* const pData, int iLen, void* pUser);
typedef void (CALLBACK *DownloadCallBack)(int iDownloadHandle, int iType, int iSubType, char* const pData, int iLen, void* pUser);
typedef void (CALLBACK *SearchFileCallBack)(int iSearchHandle, int iType, char* const pData, int iLen, void* pUser);
typedef void (CALLBACK *VoiceTalkMessageCallBack)(int iVoiceTalkHandle, int iSubType, void *pUser);
typedef void (CALLBACK *VoiceTalkStreamTransportCallBack)(int iVoiceTalkHandle, int iType, int iSubType, char* const pData, int iLen, void* pUser);


enum HPNETSDK_AUDIO_CODE {
    HPNETSDK_AUDIO_CODE_G722_1      = 0,   // G722_1
    HPNETSDK_AUDIO_CODE_G711_MU     = 1,   // G711_MU
    HPNETSDK_AUDIO_CODE_G711_A      = 2,   // G711_A
    HPNETSDK_AUDIO_CODE_G723        = 3,   // G723
    HPNETSDK_AUDIO_CODE_MP1L2       = 4,   // MP1L2
    HPNETSDK_AUDIO_CODE_MP2L2       = 5,   // MP2L2
    HPNETSDK_AUDIO_CODE_G726        = 6,   // G726
    HPNETSDK_AUDIO_CODE_AAC         = 7,   // AAC
    HPNETSDK_AUDIO_CODE_G726_A      = 8,   //G726
    HPNETSDK_AUDIO_CODE_G726_16     = 9,   //G726_16
    HPNETSDK_AUDIO_CODE_G729        = 10,  //G729
    HPNETSDK_AUDIO_CODE_ADPCM       = 11,  //ADPCM
    HPNETSDK_AUDIO_CODE_AMR_NB      = 12,  //AMR_NB
    HPNETSDK_AUDIO_CODE_RAW_DATA8   = 13,
    HPNETSDK_AUDIO_CODE_RAW_UDATA16 = 14,
    HPNETSDK_AUDIO_CODE_MP2L2_32    = 15,
    HPNETSDK_AUDIO_CODE_MP2L2_64    = 16,
    HPNETSDK_AUDIO_CODE_AAC_32      = 17,
    HPNETSDK_AUDIO_CODE_AAC_64      = 18,
    HPNETSDK_AUDIO_CODE_OPUS_8      = 19,  //OPUS 8K
    HPNETSDK_AUDIO_CODE_OPUS_16     = 20,  //OPUS 16K
    HPNETSDK_AUDIO_CODE_OPUS_48     = 21,  //OPUS 48K
    HPNETSDK_AUDIO_CODE_G729_A      = 22,  //G729_A
    HPNETSDK_AUDIO_CODE_G729_B      = 23,  //G729_B
    HPNETSDK_AUDIO_CODE_PCM         = 24,  //PCM
    HPNETSDK_AUDIO_CODE_MP3         = 25,  //MP3
    HPNETSDK_AUDIO_CODE_AC3         = 26,  //AC3
    HPNETSDK_AUDIO_CODE_RAW         = 99,  // RAW
};


typedef enum HPNet_LOCAL_CFG_TYPE
{
    HPNet_LOCAL_CFG_TYPE_PLATFORM_ADDR = 0,
    HPNet_LOCAL_CFG_TYPE_ARC_AUTH = 1,
    HPNet_LOCAL_CFG_TYPE_STREAM_MODE = 2,
    HPNet_LOCAL_CFG_TYPE_LOG = 3,
    HPNet_LOCAL_CFG_TYPE_AK_AUTH = 4
};

enum StreamDataType {
    NET_DVR_SYSHEAD = 1,
    NET_DVR_STREAMDATA = 2
};

enum HPMessageType
{
    INS_PLAY_EXCEPTION = 0,
    INS_PLAY_RECONNECT = 1,
    INS_PLAY_RECONNECT_EXCEPTION = 2,
    INS_PLAY_ARCHIVE_END = 5,
    INS_DOWNLOAD_STOP = 14,
    INS_DOWNLOAD_EXCEPTION = 15,
    INS_VOICETALK_EXCEPTION = 18,
    INS_RECORD_FILE = 20,
    INS_RECORD_SEARCH_FAILED = 22,
    INS_PLAY_ARCHIVE_EXCEPTION = 28
};

typedef struct HPNet_PLATFORM_ADDR
{
    char    szAddr[MAX_DOMAIN_LEN];
    char    szRes[1024];
};

typedef struct HPNet_ARC_AUTH
{
    char    szARCID[ARC_ID_LEN+1];
    char    szARCKey[ARC_KEY_LEN+1];
    char    szRes[512];
};

typedef struct HPNet_AK_AUTH
{
    char    szAK[AK_LEN + 1];
    char    szSK[SK_LEN + 1];
    char    szRes[512];
};

typedef struct HPNet_STREAM_MODE
{
    int    iMode;
    char   szRes[128];
};

typedef struct HPNet_LOG_CONFIG
{
    int       iLevel;
    char      szPath[HP_MAX_PATH];
    char      szRes[256];
};

typedef struct HPNet_PREVIEW_PARAM
{
    HWND              hPlayWnd;
    int               iStreamType;
    PreviewCallBack   pDataCallBack;
    char              szSafeKey[MAX_SAFEKEY_LEN];
    char              szRes[256];
};

typedef struct HPNet_PLAYBACK_PARAM
{
    HWND               hPlayWnd;
    int                iChannelNo;
    PlayBackCallBack   pDataCallBack;
    char               szStartTime[MAX_TIME_LEN];
    char               szStopTime[MAX_TIME_LEN];
    char               szSafeKey[MAX_SAFEKEY_LEN];
    char               szRes[256];
};

typedef struct HPNet_DOWNLOAD_PARAM
{
    int                 iChannelNo;
    DownloadCallBack    pDataCallBack;
    char                szStartTime[MAX_TIME_LEN];
    char                szStopTime[MAX_TIME_LEN];
    char                szSafeKey[MAX_SAFEKEY_LEN];
    char                szSaveFile[HP_MAX_PATH];
    char                szRes[256];
};

struct HPNet_SEARCH_PARAM
{
    int                 iChannelNo;
    char                szStartTime[MAX_TIME_LEN];
    char                szStopTime[MAX_TIME_LEN];
    int                 iRecordType;
    SearchFileCallBack  pCallBack;
    char                szRes[256];
};

struct HPNet_VOICETALK_PARAM
{
    int                         iChannelNo;
    VoiceTalkMessageCallBack    pMsgCallBack;
    char                        szRes[256];
};

struct HPNet_VOICETALK_STREAMTRANS_PARAM
{
    int                                     iChannelNo;
    VoiceTalkStreamTransportCallBack        pDataCallBack;
    char                                    szRes[256];
};

struct HPNet_PLAY_SYSTEM_TIME
{
    unsigned long   dwYear;
    unsigned long   dwMon;
    unsigned long   dwDay;
    unsigned long   dwHour;
    unsigned long   dwMin;
    unsigned long   dwSec;
    unsigned long   dwMs;
    char            szRes[256];
};

struct HPNet_RECT
{
    unsigned long left;
    unsigned long top;
    unsigned long right;
    unsigned long bottom;
    char          szRes[256];
};

typedef enum STREAM_MODE
{
    HPNet_CLIENT_MODE = 0,
    HPNet_SERVER_MODE = 1
};

typedef enum HPNet_PICTURE_TYPE
{
    HPNet_BMP = 0,
    HPNet_JPEG = 1
};

HP_DECLARE  bool   HP_DECLARE_API  HPNet_Init(const char* szAK, const char* szSK);
HP_DECLARE  bool   HP_DECLARE_API  HPNet_Fini();
HP_DECLARE  bool   HP_DECLARE_API  HPNet_SetLocalConfig(HPNet_LOCAL_CFG_TYPE enumType, void* const pInBuf);
HP_DECLARE  bool   HP_DECLARE_API  HPNet_GetLocalConfig(void** pOutBuf, HPNet_LOCAL_CFG_TYPE enumType);
HP_DECLARE  int    HP_DECLARE_API  HPNet_GetLastError();
HP_DECLARE  void   HP_DECLARE_API  HPNet_FreeBuf(void* pBuf);
HP_DECLARE  void   HP_DECLARE_API  HPNet_GetSDKVersion(char szSDKVersion[32]);

HP_DECLARE  int  HP_DECLARE_API  HPNet_StartRealPlay(const char* szDevSerial, const int iChannelNo, HPNet_PREVIEW_PARAM* const pPreviewParam, void* pUser);
HP_DECLARE  bool HP_DECLARE_API  HPNet_StopRealPlay(const int iRealPlayHandle);

HP_DECLARE  bool HP_DECLARE_API  HPNet_OpenPlaySound(const int iRealPlayHandle);
HP_DECLARE  bool HP_DECLARE_API  HPNet_ClosePlaySound(const int iRealPlayHandle);

HP_DECLARE  int  HP_DECLARE_API  HPNet_StartPlayBack(const char* szDevSerial, HPNet_PLAYBACK_PARAM* const pPlayBackParam, void* pUser);
HP_DECLARE  bool HP_DECLARE_API  HPNet_StopPlayBack(const int iPlayBackHandle);
HP_DECLARE  bool HP_DECLARE_API  HPNet_OpenPlayBackSound(const int iPlayBackHandle);
HP_DECLARE  bool HP_DECLARE_API  HPNet_ClosePlayBackSound(const int iPlayBackHandle);

HP_DECLARE  bool HP_DECLARE_API  HPNet_PlayBackPause(const int iPlayBackHandle);
HP_DECLARE  bool HP_DECLARE_API  HPNet_PlayBackResume(const int iPlayBackHandle);
HP_DECLARE  bool HP_DECLARE_API  HPNet_SetPlayBackScale(const int iPlayBackHandle, int iScale);

HP_DECLARE  int  HP_DECLARE_API  HPNet_StartDownloadFile(const char* szDevSerial, HPNet_DOWNLOAD_PARAM* const pDownloadParam, void* pUser);
HP_DECLARE  bool HP_DECLARE_API  HPNet_StopDownloadFile(const int iDownloadHandle);

HP_DECLARE  int  HP_DECLARE_API  HPNet_StartSearchFile(const char* szDevSerial, HPNet_SEARCH_PARAM* const pSearchParam, void* pUser);
HP_DECLARE  bool HP_DECLARE_API  HPNet_StopSearchFile(const int iSearchHandle);

HP_DECLARE  int  HP_DECLARE_API  HPNet_StartVoiceTalk(const char* szDevSerial, HPNet_VOICETALK_PARAM* const pVoiceTalkParam, void* pUser);
HP_DECLARE  bool HP_DECLARE_API  HPNet_StopVoiceTalk(const int iVoiceTalkHandle);

HP_DECLARE  int  HP_DECLARE_API  HPNet_StartVoiceTalkStreamTransport(const char* szDevSerial, HPNet_VOICETALK_STREAMTRANS_PARAM* const pVoiceTalkParam, void* pUser, int* pStreamDataType);
HP_DECLARE  bool HP_DECLARE_API  HPNet_StopVoiceTalkStreamTransport(const int iVoiceTalkHandle);
HP_DECLARE  bool HP_DECLARE_API  HPNet_SendVoiceTalkStreamData(const int iVoiceTalkHandle, void* pDataBuf, unsigned int iDataSize);

HP_DECLARE  bool HP_DECLARE_API  HPNet_DecryptPicture(const char* szPicURL, const char* szSerial, const char* szSafeKey, void** pPicBuf, int* iPicLen);

HP_DECLARE long HP_DECLARE_API  HPNet_GetPlayBackPlayCtrlHandle(const int iPlayBackHandle);

HP_DECLARE long HP_DECLARE_API  HPNet_GetRealPlayPlayCtrlHandle(const int iRealPlayHandle);

HP_DECLARE  bool HP_DECLARE_API  HPNet_RealPlayManualSnap(const int iRealPlayHandle, HPNet_PICTURE_TYPE enumType, void** pOutBuf, int* iLength);

HP_DECLARE  bool HP_DECLARE_API  HPNet_PlayBackManualSnap(const int iPlayBackHandle, HPNet_PICTURE_TYPE enumType, void** pOutBuf, int* iLength);

HP_DECLARE  bool HP_DECLARE_API  HPNet_GetPlayCtrlSystemTime(const int iHandle, HPNet_PLAY_SYSTEM_TIME* pstSystemTime);

HP_DECLARE  bool HP_DECLARE_API  HPNet_RealPlayZoomIn(const int iRealPlayHandle, DWORD nRegionNum, HWND hDestWnd, HPNet_RECT* pSrcRect, bool bEnabl);

HP_DECLARE  bool HP_DECLARE_API  HPNet_PlayBackZoomIn(const int iPlayBackHandle, DWORD nRegionNum, HWND hDestWnd, HPNet_RECT* pSrcRect, bool bEnabl);

HP_DECLARE  bool HP_DECLARE_API  HPNet_GetRealPlayPictureSize(const int iRealPlayHandle, LONG* pWidth, LONG* pHeight);

HP_DECLARE  bool HP_DECLARE_API  HPNet_GetPlayBackPictureSize(const int iPlayBackHandle, LONG* pWidth, LONG* pHeight);
#endif
