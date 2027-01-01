// MICPE-setup native GUI. GPL-3.0-or-later.
// Skeleton borrowed in spirit from a user-supplied GPT draft (native Win32,
// background thread + log messages, guardrails); rewritten here with
// install.mic discovery, disk identity, space precheck, index list and
// log-to-file. No registry writes, no auto clear-disk, no auto reboot.
#define UNICODE
#define _UNICODE
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <commctrl.h>
#include <commdlg.h>
#include <shellapi.h>
#include <winioctl.h>
#include <algorithm>
#include <cwctype>
#include <filesystem>
#include <fstream>
#include <string>
#include <thread>
#include <vector>
#pragma comment(lib, "comctl32.lib")
#pragma comment(lib, "comdlg32.lib")
#pragma comment(lib, "shell32.lib")
namespace fs = std::filesystem;
using std::wstring;

static const UINT WM_LOG = WM_APP + 1;
static const UINT WM_DONE = WM_APP + 2;
enum { ID_SRC=100, ID_BROWSE, ID_RESCAN, ID_INDEX, ID_TARGET, ID_FMT, ID_BOOT,
       ID_UNATTEND, ID_XML, ID_INSTALL, ID_PART, ID_LOG, ID_STATUS };
struct Source { wstring root, image, name; bool marker=false, broken=false; };
struct IndexInfo { int index=0; wstring name; unsigned long long size=0; };
struct Target { wstring root, label, guid; DWORD disk=0xFFFFFFFF; unsigned long long total=0, freeBytes=0; };
static HWND g_wnd=nullptr; static std::vector<Source> g_sources;
static std::vector<IndexInfo> g_indexes; static std::vector<Target> g_targets;
static bool g_busy=false; static wstring g_logPath;

static wstring Lower(wstring s){ std::transform(s.begin(),s.end(),s.begin(),[](wchar_t c){return (wchar_t)towlower(c);}); return s; }
static wstring Quote(const wstring& s){ wstring o=L"\""; for(wchar_t c:s){ if(c==L'"') o+=L"\\\""; else o+=c; } return o+L"\""; }
static wstring Trim(const wstring& s){ size_t a=s.find_first_not_of(L" \t\r\n"); if(a==wstring::npos) return L""; size_t b=s.find_last_not_of(L" \t\r\n"); return s.substr(a,b-a+1); }
static wstring RootOf(const wstring& p){ if(p.size()>=3 && p[1]==L':') return p.substr(0,3); return p; }
static wstring PeRoot(){ wchar_t buf[MAX_PATH]{}; GetWindowsDirectoryW(buf,MAX_PATH); return RootOf(buf); }
static bool Exists(const wstring& p){ return GetFileAttributesW(p.c_str())!=INVALID_FILE_ATTRIBUTES; }
static unsigned long long FileSize(const wstring& p){ WIN32_FILE_ATTRIBUTE_DATA d{}; if(!GetFileAttributesExW(p.c_str(),GetFileExInfoStandard,&d)) return 0; return ((unsigned long long)d.nFileSizeHigh<<32)|d.nFileSizeLow; }
static wstring FmtGB(unsigned long long b){ wchar_t buf[64]; swprintf_s(buf,L"%.1f GB",(double)b/1073741824.0); return buf; }

static void LogLine(const wstring& s){
  auto* copy=new wstring(s+L"\r\n");
  if(g_wnd) PostMessageW(g_wnd,WM_LOG,0,(LPARAM)copy); else delete copy;
  if(!g_logPath.empty()){ std::wofstream f(g_logPath,std::ios::app); f<<s<<L"\n"; }
}
static int RunCapture(const wstring& cmd, wstring& out){
  SECURITY_ATTRIBUTES sa{sizeof(sa),nullptr,TRUE}; HANDLE rd=nullptr,wr=nullptr;
  if(!CreatePipe(&rd,&wr,&sa,0)) return -1; SetHandleInformation(rd,HANDLE_FLAG_INHERIT,0);
  STARTUPINFOW si{}; si.cb=sizeof(si); si.dwFlags=STARTF_USESTDHANDLES|STARTF_USESHOWWINDOW;
  si.wShowWindow=SW_HIDE; si.hStdOutput=wr; si.hStdError=wr; si.hStdInput=GetStdHandle(STD_INPUT_HANDLE);
  PROCESS_INFORMATION pi{}; wstring c=cmd;
  BOOL ok=CreateProcessW(nullptr,c.data(),nullptr,nullptr,TRUE,CREATE_NO_WINDOW,nullptr,nullptr,&si,&pi);
  CloseHandle(wr); if(!ok){ CloseHandle(rd); return -1; }
  std::string bytes; char buf[4096]; DWORD n=0;
  while(ReadFile(rd,buf,sizeof(buf),&n,nullptr)&&n) bytes.append(buf,n);
  CloseHandle(rd); WaitForSingleObject(pi.hProcess,INFINITE);
  DWORD code=1; GetExitCodeProcess(pi.hProcess,&code);
  CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
  int len=MultiByteToWideChar(CP_UTF8,0,bytes.data(),(int)bytes.size(),nullptr,0);
  if(len<=0){ len=MultiByteToWideChar(CP_ACP,0,bytes.data(),(int)bytes.size(),nullptr,0);
    out.assign(len,L'\0'); MultiByteToWideChar(CP_ACP,0,bytes.data(),(int)bytes.size(),out.data(),len); }
  else { out.assign(len,L'\0'); MultiByteToWideChar(CP_UTF8,0,bytes.data(),(int)bytes.size(),out.data(),len); }
  return (int)code;
}
static wstring ReadFirstLine(const wstring& p){
  std::ifstream f(p,std::ios::binary); std::string line; if(!std::getline(f,line)) return L"";
  if(line.size()>=3 && (unsigned char)line[0]==0xEF) line=line.substr(3);
  int len=MultiByteToWideChar(CP_UTF8,0,line.data(),(int)line.size(),nullptr,0);
  if(len<=0) return L""; wstring o(len,L'\0');
  MultiByteToWideChar(CP_UTF8,0,line.data(),(int)line.size(),o.data(),len);
  if(!o.empty()&&o[0]==0xFEFF) o=o.substr(1); return Trim(o);
}
static bool IsImage(const wstring& p){
  wstring e=Lower(fs::path(p).extension().wstring());
  return (e==L".wim"||e==L".esd") && FileSize(p) > 512ull*1024*1024;
}
static std::vector<Source> Discover(){
  std::vector<Source> found; DWORD mask=GetLogicalDrives();
  for(int i=0;i<26;i++){ if(!(mask&(1u<<i))) continue;
    wstring root; root+=(wchar_t)(L'A'+i); root+=L":\\";
    if(GetDriveTypeW(root.c_str())==DRIVE_CDROM && !Exists(root+L"install.mic")) { /* still scan below */ }
    wstring marker=root+L"install.mic";
    if(Exists(marker)){
      Source s; s.root=root; s.marker=true; s.name=ReadFirstLine(marker);
      s.image=root+L"sources\\install.wim";
      if(!IsImage(s.image)){ s.broken=true; s.image.clear(); }
      found.push_back(s); continue;
    }
    const wchar_t* cand[]={L"sources\\install.wim",L"install.wim",L"sources\\install.esd"};
    wstring hit;
    for(auto c:cand) if(IsImage(root+c)){ hit=root+c; break; }
    if(hit.empty()){
      WIN32_FIND_DATAW fd{}; HANDLE h=FindFirstFileW((root+L"*.esd").c_str(),&fd);
      if(h!=INVALID_HANDLE_VALUE){ do{ if(IsImage(root+fd.cFileName)){ hit=root+fd.cFileName; break; } }while(FindNextFileW(h,&fd)); FindClose(h); }
    }
    if(!hit.empty()){ Source s; s.root=root; s.image=hit; s.name=fs::path(hit).stem().wstring(); found.push_back(s); }
  }
  std::stable_sort(found.begin(),found.end(),[](const Source&a,const Source&b){ return a.marker>b.marker; });
  return found;
}
static DWORD DiskNumberOf(const wstring& root){
  wstring dev=L"\\\\.\\"+root.substr(0,2);
  HANDLE h=CreateFileW(dev.c_str(),0,FILE_SHARE_READ|FILE_SHARE_WRITE,nullptr,OPEN_EXISTING,0,nullptr);
  if(h==INVALID_HANDLE_VALUE) return 0xFFFFFFFF;
  STORAGE_DEVICE_NUMBER sdn{}; DWORD ret=0;
  BOOL ok=DeviceIoControl(h,IOCTL_STORAGE_GET_DEVICE_NUMBER,nullptr,0,&sdn,sizeof(sdn),&ret,nullptr);
  CloseHandle(h); return ok?sdn.DeviceNumber:0xFFFFFFFF;
}
static std::vector<Target> ListTargets(){
  std::vector<Target> out; DWORD mask=GetLogicalDrives();
  for(int i=0;i<26;i++){ if(!(mask&(1u<<i))) continue;
    wstring root; root+=(wchar_t)(L'A'+i); root+=L":\\";
    UINT dt=GetDriveTypeW(root.c_str());
    if(dt!=DRIVE_FIXED && dt!=DRIVE_REMOVABLE) continue;
    ULARGE_INTEGER freeB{},total{}; if(!GetDiskFreeSpaceExW(root.c_str(),&freeB,&total,nullptr)) continue;
    wchar_t label[MAX_PATH]{}, fsname[MAX_PATH]{};
    GetVolumeInformationW(root.c_str(),label,MAX_PATH,nullptr,nullptr,nullptr,fsname,MAX_PATH);
    wchar_t guid[MAX_PATH]{}; GetVolumeNameForVolumeMountPointW(root.c_str(),guid,MAX_PATH);
    Target t; t.root=root; t.label=label; t.guid=guid; t.disk=DiskNumberOf(root);
    t.total=total.QuadPart; t.freeBytes=freeB.QuadPart; out.push_back(t);
  }
  return out;
}
static std::vector<IndexInfo> ParseWimInfo(const wstring& out){
  std::vector<IndexInfo> v; IndexInfo* cur=nullptr; size_t pos=0;
  while(pos<out.size()){ size_t e=out.find(L'\n',pos); if(e==wstring::npos) e=out.size();
    wstring line=Trim(out.substr(pos,e-pos)); pos=e+1;
    auto field=[&](const wchar_t* k)->wstring{ wstring p=k; if(line.rfind(p,0)==0){ size_t c=line.find(L':'); if(c!=wstring::npos) return Trim(line.substr(c+1)); } return L""; };
    wstring idx=field(L"Index");
    if(!idx.empty()){ v.push_back(IndexInfo{}); cur=&v.back(); cur->index=_wtoi(idx.c_str()); continue; }
    if(!cur) continue;
    wstring nm=field(L"Name"); if(!nm.empty()&&cur->name.empty()) cur->name=nm;
    wstring sz=field(L"Size");
    if(!sz.empty()){ wstring d; for(wchar_t c:sz) if(iswdigit(c)) d+=c; if(!d.empty()) cur->size=_wcstoui64(d.c_str(),nullptr,10); }
  }
  return v;
}
static HWND Mk(HWND p,const wchar_t* cls,const wchar_t* txt,int x,int y,int w,int h,int id,DWORD style=0){
  return CreateWindowExW(0,cls,txt,WS_CHILD|WS_VISIBLE|style,x,y,w,h,p,(HMENU)(INT_PTR)id,GetModuleHandleW(nullptr),nullptr);
}
static wstring ComboText(HWND h){ int i=(int)SendMessageW(h,CB_GETCURSEL,0,0); if(i<0) return L"";
  int len=(int)SendMessageW(h,CB_GETLBTEXTLEN,i,0); wstring s(len,L'\0');
  SendMessageW(h,CB_GETLBTEXT,i,(LPARAM)s.data()); return s; }
static void SetBusy(bool b){
  g_busy=b;
  for(int id:{ID_SRC,ID_BROWSE,ID_RESCAN,ID_INDEX,ID_TARGET,ID_FMT,ID_BOOT,ID_UNATTEND,ID_INSTALL,ID_PART})
    EnableWindow(GetDlgItem(g_wnd,id),!b);
}
static void RefreshIndexes(const wstring& image){
  g_indexes.clear(); HWND cb=GetDlgItem(g_wnd,ID_INDEX); SendMessageW(cb,CB_RESETCONTENT,0,0);
  if(image.empty()) return;
  std::thread([image]{
    wstring out; int rc=RunCapture(L"dism.exe /English /Get-WimInfo /WimFile:"+Quote(image),out);
    if(rc!=0){ LogLine(L"DISM Get-WimInfo failed, exit "+std::to_wstring(rc)); return; }
    auto v=ParseWimInfo(out);
    PostMessageW(g_wnd,WM_APP+3,0,(LPARAM)new std::vector<IndexInfo>(v));
  }).detach();
}
static void RefreshAll(){
  g_sources=Discover(); g_targets=ListTargets();
  HWND src=GetDlgItem(g_wnd,ID_SRC); SendMessageW(src,CB_RESETCONTENT,0,0);
  for(auto&s:g_sources){
    wstring t=(s.marker?L"[install.mic] ":L"")+ (s.name.empty()?s.root:s.name) + L"  " +
      (s.broken?L"(标记存在但映像缺失)":s.image);
    SendMessageW(src,CB_ADDSTRING,0,(LPARAM)t.c_str());
  }
  if(!g_sources.empty()){ SendMessageW(src,CB_SETCURSEL,0,0); RefreshIndexes(g_sources[0].image); }
  HWND tg=GetDlgItem(g_wnd,ID_TARGET); SendMessageW(tg,CB_RESETCONTENT,0,0);
  for(auto&t:g_targets){
    wstring s=t.root+L" "+t.label+L"  磁盘"+(t.disk==0xFFFFFFFF?L"?":std::to_wstring(t.disk))+
      L"  总 "+FmtGB(t.total)+L"  可用 "+FmtGB(t.freeBytes);
    SendMessageW(tg,CB_ADDSTRING,0,(LPARAM)s.c_str());
  }
  // Default: largest free non-PE volume.
  int best=-1; unsigned long long bf=0;
  for(int i=0;i<(int)g_targets.size();i++)
    if(Lower(g_targets[i].root)!=Lower(PeRoot()) && g_targets[i].freeBytes>bf){ bf=g_targets[i].freeBytes; best=i; }
  if(best>=0) SendMessageW(tg,CB_SETCURSEL,best,0);
  LogLine(L"发现 "+std::to_wstring(g_sources.size())+L" 个装机源，"+std::to_wstring(g_targets.size())+L" 个目标卷。");
}
struct Job { wstring image,target,xml; int index=1; bool fmt=false,boot=true,unattend=false;
             unsigned long long need=0,freeBytes=0; };
static void Deploy(Job j){
  auto step=[&](const wstring& cmd)->bool{
    LogLine(L"> "+cmd); wstring out; int rc=RunCapture(cmd,out);
    if(!Trim(out).empty()) LogLine(Trim(out));
    if(rc!=0){ LogLine(L"失败，退出码 "+std::to_wstring(rc)); return false; } return true;
  };
  bool ok=true;
  if(j.fmt) ok=step(L"cmd.exe /c format "+j.target.substr(0,2)+L" /FS:NTFS /Q /Y /V:Windows");
  if(ok) ok=step(L"dism.exe /English /Apply-Image /ImageFile:"+Quote(j.image)+
                 L" /Index:"+std::to_wstring(j.index)+L" /ApplyDir:"+Quote(j.target));
  if(ok&&j.unattend&&!j.xml.empty()){
    std::error_code ec; fs::copy_file(j.xml,j.target+L"autounattend.xml",fs::copy_options::overwrite_existing,ec);
    if(ec){ LogLine(L"无人值守复制失败"); ok=false; } else LogLine(L"已写入 autounattend.xml");
  }
  if(ok&&j.boot) ok=step(L"bcdboot.exe "+Quote(j.target+L"Windows")+L" /s "+j.target.substr(0,2)+L" /f ALL");
  LogLine(ok?L"安装完成。请手动重启（本工具不自动重启）。":L"安装未完成，见上方日志。");
  PostMessageW(g_wnd,WM_DONE,ok?1:0,0);
}
static void StartInstall(){
  int si=(int)SendMessageW(GetDlgItem(g_wnd,ID_SRC),CB_GETCURSEL,0,0);
  int ti=(int)SendMessageW(GetDlgItem(g_wnd,ID_TARGET),CB_GETCURSEL,0,0);
  int ii=(int)SendMessageW(GetDlgItem(g_wnd,ID_INDEX),CB_GETCURSEL,0,0);
  if(si<0||ti<0||ii<0){ MessageBoxW(g_wnd,L"请先选择镜像、版本和目标分区。",L"MICPE-setup",MB_OK|MB_ICONWARNING); return; }
  const Source& s=g_sources[si]; const Target& t=g_targets[ti]; const IndexInfo& ix=g_indexes[ii];
  if(s.broken||s.image.empty()){ MessageBoxW(g_wnd,L"标记存在但映像缺失，不能安装。",L"MICPE-setup",MB_OK|MB_ICONERROR); return; }
  if(Lower(t.root)==Lower(PeRoot())){ MessageBoxW(g_wnd,L"不能安装到 PE 所在卷。",L"MICPE-setup",MB_OK|MB_ICONERROR); return; }
  if(Lower(t.root)==Lower(RootOf(s.image))){ MessageBoxW(g_wnd,L"目标卷与镜像所在卷相同，已拦截。",L"MICPE-setup",MB_OK|MB_ICONERROR); return; }
  Job j; j.image=s.image; j.target=t.root; j.index=ix.index;
  j.fmt=SendMessageW(GetDlgItem(g_wnd,ID_FMT),BM_GETCHECK,0,0)==BST_CHECKED;
  j.boot=SendMessageW(GetDlgItem(g_wnd,ID_BOOT),BM_GETCHECK,0,0)==BST_CHECKED;
  j.unattend=SendMessageW(GetDlgItem(g_wnd,ID_UNATTEND),BM_GETCHECK,0,0)==BST_CHECKED;
  wchar_t xml[MAX_PATH]{}; GetDlgItemTextW(g_wnd,ID_XML,xml,MAX_PATH); j.xml=xml;
  j.need=(unsigned long long)(ix.size*1.15)+100ull*1024*1024; j.freeBytes=t.freeBytes;
  if(!j.fmt && t.freeBytes<j.need){
    MessageBoxW(g_wnd,(L"空间不足：需要约 "+FmtGB(j.need)+L"，可用 "+FmtGB(t.freeBytes)+L"。").c_str(),
                L"MICPE-setup",MB_OK|MB_ICONERROR); return;
  }
  if(j.fmt && t.total<j.need){
    MessageBoxW(g_wnd,L"目标分区总容量不足。",L"MICPE-setup",MB_OK|MB_ICONERROR); return;
  }
  wstring msg=L"即将把镜像安装到 "+t.root+L"（磁盘 "+
    (t.disk==0xFFFFFFFF?L"?":std::to_wstring(t.disk))+L"，"+t.guid+L"）\n镜像："+s.image+
    L"\n版本："+ix.name+L"\n格式化："+(j.fmt?L"是（该分区数据将被清除）":L"否")+
    L"\n\n确认继续？";
  if(MessageBoxW(g_wnd,msg.c_str(),L"二次确认",MB_YESNO|MB_ICONWARNING|MB_DEFBUTTON2)!=IDYES) return;
  SetBusy(true); LogLine(L"开始安装到 "+t.root);
  std::thread(Deploy,j).detach();
}
static LRESULT CALLBACK WndProc(HWND h,UINT m,WPARAM w,LPARAM l){
  switch(m){
  case WM_CREATE: {
    g_wnd=h;
    wchar_t tmp[MAX_PATH]{}; GetTempPathW(MAX_PATH,tmp);
    g_logPath=wstring(tmp)+L"micpe-setup.log";
    HFONT font=CreateFontW(-16,0,0,0,FW_NORMAL,0,0,0,DEFAULT_CHARSET,0,0,CLEARTYPE_QUALITY,0,L"Segoe UI");
    auto mk=[&](const wchar_t*cls,const wchar_t*txt,int x,int y,int ww,int hh,int id,DWORD st=0){
      HWND c=Mk(h,cls,txt,x,y,ww,hh,id,st); SendMessageW(c,WM_SETFONT,(WPARAM)font,TRUE); return c; };
    mk(L"STATIC",L"装机源（install.mic 自动发现）",20,16,420,22,0);
    mk(L"COMBOBOX",L"",20,40,560,200,ID_SRC,CBS_DROPDOWNLIST|WS_VSCROLL);
    mk(L"BUTTON",L"浏览…",590,40,80,26,ID_BROWSE);
    mk(L"BUTTON",L"重新扫描",680,40,80,26,ID_RESCAN);
    mk(L"STATIC",L"系统版本",20,76,200,22,0);
    mk(L"COMBOBOX",L"",20,100,560,200,ID_INDEX,CBS_DROPDOWNLIST|WS_VSCROLL);
    mk(L"STATIC",L"目标分区（磁盘号/容量/可用）",20,136,420,22,0);
    mk(L"COMBOBOX",L"",20,160,740,200,ID_TARGET,CBS_DROPDOWNLIST|WS_VSCROLL);
    mk(L"BUTTON",L"格式化系统分区",20,196,180,24,ID_FMT,BS_AUTOCHECKBOX);
    HWND boot=mk(L"BUTTON",L"自动修复引导 (BCDBoot ALL)",210,196,240,24,ID_BOOT,BS_AUTOCHECKBOX);
    SendMessageW(boot,BM_SETCHECK,BST_CHECKED,0);
    mk(L"BUTTON",L"使用无人值守",460,196,150,24,ID_UNATTEND,BS_AUTOCHECKBOX);
    mk(L"EDIT",L"",20,226,740,26,ID_XML,WS_BORDER|ES_AUTOHSCROLL);
    mk(L"BUTTON",L"开始安装",20,262,160,38,ID_INSTALL,BS_DEFPUSHBUTTON);
    mk(L"BUTTON",L"打开 DiskGenius",200,262,180,38,ID_PART);
    mk(L"STATIC",L"日志（同时落盘到临时目录 micpe-setup.log）",20,312,500,22,0);
    mk(L"EDIT",L"",20,336,740,170,ID_LOG,WS_BORDER|ES_MULTILINE|ES_READONLY|WS_VSCROLL);
    RefreshAll(); return 0; }
  case WM_COMMAND: {
    int id=LOWORD(w);
    if(id==ID_RESCAN&&!g_busy) RefreshAll();
    else if(id==ID_SRC&&HIWORD(w)==CBN_SELCHANGE){
      int i=(int)SendMessageW(GetDlgItem(h,ID_SRC),CB_GETCURSEL,0,0);
      if(i>=0&&i<(int)g_sources.size()) RefreshIndexes(g_sources[i].image);
    } else if(id==ID_BROWSE&&!g_busy){
      wchar_t file[MAX_PATH]{}; OPENFILENAMEW ofn{}; ofn.lStructSize=sizeof(ofn); ofn.hwndOwner=h;
      ofn.lpstrFilter=L"镜像 (*.wim;*.esd)\0*.wim;*.esd\0所有文件\0*.*\0";
      ofn.lpstrFile=file; ofn.nMaxFile=MAX_PATH; ofn.Flags=OFN_FILEMUSTEXIST;
      if(GetOpenFileNameW(&ofn)){
        Source s; s.root=RootOf(file); s.image=file; s.name=fs::path(file).stem().wstring();
        g_sources.insert(g_sources.begin(),s);
        HWND cb=GetDlgItem(h,ID_SRC); SendMessageW(cb,CB_INSERTSTRING,0,(LPARAM)s.image.c_str());
        SendMessageW(cb,CB_SETCURSEL,0,0); RefreshIndexes(s.image);
      }
    } else if(id==ID_INSTALL&&!g_busy) StartInstall();
    else if(id==ID_PART){
      const wchar_t* paths[]={L"X:\\Program Files\\DiskGenius.exe",L"DiskGenius.exe"};
      bool launched=false;
      for(auto p:paths) if((INT_PTR)ShellExecuteW(h,L"open",p,nullptr,nullptr,SW_SHOWNORMAL)>32){ launched=true; break; }
      if(!launched) MessageBoxW(h,L"未找到 DiskGenius，请从工具包启动。",L"MICPE-setup",MB_OK|MB_ICONWARNING);
    }
    return 0; }
  case WM_LOG: {
    auto* s=(wstring*)l; HWND log=GetDlgItem(h,ID_LOG);
    int len=GetWindowTextLengthW(log); SendMessageW(log,EM_SETSEL,len,len);
    SendMessageW(log,EM_REPLACESEL,FALSE,(LPARAM)s->c_str()); delete s; return 0; }
  case WM_APP+3: {
    auto* v=(std::vector<IndexInfo>*)l; g_indexes=*v; delete v;
    HWND cb=GetDlgItem(h,ID_INDEX); SendMessageW(cb,CB_RESETCONTENT,0,0);
    for(auto&ix:g_indexes){
      wstring t=std::to_wstring(ix.index)+L". "+ix.name+L"  ("+FmtGB(ix.size)+L")";
      SendMessageW(cb,CB_ADDSTRING,0,(LPARAM)t.c_str());
    }
    if(!g_indexes.empty()) SendMessageW(cb,CB_SETCURSEL,0,0);
    return 0; }
  case WM_DONE: SetBusy(false); return 0;
  case WM_DESTROY: PostQuitMessage(0); return 0;
  }
  return DefWindowProcW(h,m,w,l);
}
int WINAPI wWinMain(HINSTANCE inst,HINSTANCE,LPWSTR,int show){
  INITCOMMONCONTROLSEX icc{sizeof(icc),ICC_STANDARD_CLASSES}; InitCommonControlsEx(&icc);
  WNDCLASSW wc{}; wc.lpfnWndProc=WndProc; wc.hInstance=inst; wc.lpszClassName=L"MICPESetupWnd";
  wc.hCursor=LoadCursorW(nullptr,IDC_ARROW); wc.hbrBackground=(HBRUSH)(COLOR_WINDOW+1);
  RegisterClassW(&wc);
  HWND h=CreateWindowExW(0,wc.lpszClassName,L"MICPE-setup 一键装机",WS_OVERLAPPED|WS_CAPTION|WS_SYSMENU|WS_MINIMIZEBOX,
                         CW_USEDEFAULT,CW_USEDEFAULT,800,560,nullptr,nullptr,inst,nullptr);
  if(!h) return 1; ShowWindow(h,show); UpdateWindow(h);
  MSG msg{}; while(GetMessageW(&msg,nullptr,0,0)>0){ TranslateMessage(&msg); DispatchMessageW(&msg); }
  return (int)msg.wParam;
}
