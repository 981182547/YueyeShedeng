#include "ui.h"
#include "refresh_policy.h"
#include "input_policy.h"
#define LODEPNG_NO_COMPILE_CPP
#include "src/libs/lodepng/lodepng.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <string>
#include <vector>

using spotlight::ProductUi;
using spotlight::UiAction;
using spotlight::UiPage;
using spotlight::UiState;
LV_FONT_DECLARE(sp_cn_20);
// Export the actual static LVGL layers for the mobile dial gallery.
namespace spotlight {
struct DialTemplate {
  static void HideLiveLayers(ProductUi &ui) {
    for(auto *o:{ui.main_value_,ui.status_,ui.secondary_,ui.horizon_line_})
      if(o)lv_obj_add_flag(o,LV_OBJ_FLAG_HIDDEN);
    for(auto *arc:ui.track_segments_)if(arc)lv_obj_add_flag(arc,LV_OBJ_FLAG_HIDDEN);
  }
};
}
namespace {
constexpr int side=480;
std::array<uint16_t,spotlight::kUiBufferBytes/2> draw_buffer{};
std::array<uint16_t,side*side> pixels{};
lv_display_t *display=nullptr;
lv_indev_t *pointer=nullptr;
spotlight::TouchEvents touch_events;
int checks=0,flushes=0;
lv_area_t exit_button{};
bool watch_exit=false;
void Check(bool ok,const char *message) {
  ++checks;
  if(!ok)throw std::runtime_error(message);
}
void Flush(lv_display_t *d,const lv_area_t *a,uint8_t *data) {
  if(watch_exit) {
    Check(a->x2<exit_button.x1 || a->x1>exit_button.x2 ||
          a->y2<exit_button.y1 || a->y1>exit_button.y2,
          "voice refresh touched the unchanged exit button");
  }
  const auto stride=lv_display_get_buf_active(d)->header.stride;
  Check(ojoy::display::AlignedWindow(a->x1,a->y1,a->x2-a->x1+1,a->y2-a->y1+1,stride/2),
        "every partial LCD transfer meets CH13613 even window requirements");
  for(int y=a->y1;y<=a->y2;++y) {
    auto *src=reinterpret_cast<uint16_t*>(data+(y-a->y1)*stride);
    for(int x=a->x1;x<=a->x2;++x)pixels[y*side+x]=*src++;
  }
  ++flushes;lv_display_flush_ready(d);
}
void ReadPointer(lv_indev_t *,lv_indev_data_t *data) {
  spotlight::ReportTouch(data,touch_events.Read(lv_tick_get()));
}
void Advance(ProductUi &ui,const UiState &s,int ms=35) {
  for(int elapsed=0;elapsed<ms;elapsed+=5) {
    ui.Update(s);lv_tick_inc(5);lv_timer_handler();
  }
  lv_refr_now(display);
}
void Pointer(ProductUi &ui,const UiState &s,int x,int y,bool pressed,int ms=40) {
  touch_events.Sample(true,{pressed,x,y},lv_tick_get());Advance(ui,s,ms);
}
lv_obj_t *FindLabel(lv_obj_t *root,const std::string &text) {
  if(lv_obj_check_type(root,&lv_label_class)&&text==lv_label_get_text(root))return root;
  for(uint32_t i=0;i<lv_obj_get_child_count(root);++i)
    if(auto *found=FindLabel(lv_obj_get_child(root,i),text))return found;
  return nullptr;
}
lv_obj_t *FindType(lv_obj_t *root,const lv_obj_class_t *type,int &skip) {
  if(lv_obj_check_type(root,type)&&skip--==0)return root;
  for(uint32_t i=0;i<lv_obj_get_child_count(root);++i)
    if(auto *found=FindType(lv_obj_get_child(root,i),type,skip))return found;
  return nullptr;
}
lv_obj_t *Slider(int index=0) {
  auto *o=FindType(lv_screen_active(),&lv_slider_class,index);
  Check(o!=nullptr,"slider exists");return o;
}
void Tap(ProductUi &ui,const UiState &s,const char *text) {
  auto *label=FindLabel(lv_screen_active(),text);Check(label!=nullptr,text);
  lv_area_t area;lv_obj_get_coords(lv_obj_get_parent(label),&area);
  const int x=(area.x1+area.x2)/2,y=(area.y1+area.y2)/2;
  Pointer(ui,s,x,y,true);Pointer(ui,s,x,y,false);
}
void BufferedTap(ProductUi &ui,const UiState &s,const char *text) {
  auto *label=FindLabel(lv_screen_active(),text);Check(label!=nullptr,text);
  lv_area_t area;lv_obj_get_coords(lv_obj_get_parent(label),&area);
  const auto now=lv_tick_get();
  touch_events.Sample(true,{true,int((area.x1+area.x2)/2),int((area.y1+area.y2)/2)},now+5);
  touch_events.Sample(true,{false,0,0},now+17);
  lv_tick_inc(80); // Both physical edges happened while the UI was occupied.
  Advance(ui,s,25);
}
void CheckText(lv_obj_t *root) {
  if(lv_obj_check_type(root,&lv_label_class)) {
    lv_area_t a;lv_obj_get_coords(root,&a);
    const auto *font=lv_obj_get_style_text_font(root,LV_PART_MAIN);
    lv_point_t measured{};
    lv_text_get_size(&measured,lv_label_get_text(root),font,
      lv_obj_get_style_text_letter_space(root,LV_PART_MAIN),lv_obj_get_style_text_line_space(root,LV_PART_MAIN),
      lv_obj_get_width(root),LV_TEXT_FLAG_NONE);
    if(lv_obj_get_style_text_align(root,LV_PART_MAIN)==LV_TEXT_ALIGN_CENTER) a.x1+=(lv_obj_get_width(root)-measured.x)/2;
    a.x2=a.x1+measured.x-1;a.y2=a.y1+std::min(measured.y,lv_obj_get_height(root))-1;
    // Visible text, excluding empty alignment space, must fit the round glass.
    for(int x:{a.x1,a.x2})for(int y:{a.y1,a.y2})
      Check((x-240)*(x-240)+(y-240)*(y-240)<240*240,"text outside round glass");
    const auto *str=reinterpret_cast<const unsigned char*>(lv_label_get_text(root));
    for(size_t i=0;str[i];) {
      uint32_t c=str[i++];
      if(c>=0xf0){c&=7;for(int n=0;n<3;++n)c=(c<<6)|(str[i++]&63);}
      else if(c>=0xe0){c&=15;for(int n=0;n<2;++n)c=(c<<6)|(str[i++]&63);}
      else if(c>=0xc0){c&=31;c=(c<<6)|(str[i++]&63);}
      if(c>=32){lv_font_glyph_dsc_t dsc{};Check(lv_font_get_glyph_dsc(font,&dsc,c,0),"missing UI glyph");}
    }
  }
  for(uint32_t i=0;i<lv_obj_get_child_count(root);++i)CheckText(lv_obj_get_child(root,i));
}
std::vector<unsigned char> Frame() {
  std::vector<unsigned char> rgba(side*side*4);
  for(int y=0;y<side;++y)for(int x=0;x<side;++x) {
    const auto value=pixels[y*side+x];auto *out=&rgba[(y*side+x)*4];
    if((x-239.5)*(x-239.5)+(y-239.5)*(y-239.5)<=240.*240.) {
      out[0]=((value>>11)&31)*255/31;out[1]=((value>>5)&63)*255/63;out[2]=(value&31)*255/31;
    }
    out[3]=255;
  }
  return rgba;
}
void Save(const std::filesystem::path &path,const std::vector<unsigned char> &rgba,unsigned w=side,unsigned h=side) {
  unsigned char *encoded=nullptr;size_t bytes=0;
  Check(lodepng_encode32(&encoded,&bytes,rgba.data(),w,h)==0,"PNG encode failed");
  std::ofstream file(path,std::ios::binary);
  file.write(reinterpret_cast<const char*>(encoded),bytes);
  std::free(encoded);
  Check(file.good(),"PNG write failed");
}
uint32_t Fill(lv_obj_t *o) {return lv_color_to_u32(lv_obj_get_style_bg_color(o,LV_PART_MAIN));}
}
int main(int argc,char **argv) {
 try {
  static_assert(LVGL_VERSION_MAJOR==9&&LVGL_VERSION_MINOR==4,"Use actual LVGL 9.4");
  const std::filesystem::path output=argc>1?argv[1]:"host_screenshots";
  std::filesystem::create_directories(output);
  lv_init();display=lv_display_create(side,side);
  spotlight::ConfigureDisplayRefresh(display,draw_buffer.data());
  lv_display_set_flush_cb(display,Flush);
  pointer=lv_indev_create();spotlight::ConfigureTouchInput(pointer);
  lv_indev_set_read_cb(pointer,ReadPointer);lv_indev_set_display(pointer,display);
  lv_indev_set_long_press_time(pointer,400);
  UiState state;state.battery=78;state.brightness=72;state.volume=45;state.backlight=80;
  state.wifi=state.ble=state.voice=state.factory_ready=state.bound=true;
  state.pose_valid=true;state.phase=1;state.roll=8;state.pitch=-3.2f;state.mask=0x10000411;
  ProductUi ui;
  struct Action {UiAction action;int value;};std::vector<Action> actions;
  ui.Init([&](UiAction action,int value){
    actions.push_back({action,value});
    switch(action) {
      case UiAction::VoiceStart:state.phase=2;state.dialog=true;break;
      case UiAction::CancelVoice:state.phase=1;state.dialog=false;break;
      case UiAction::Mode:state.color=value;break;
      case UiAction::Dial:state.dial=value;break;
      case UiAction::Brightness:state.brightness=value;break;
      case UiAction::Volume:state.volume=value;break;
      case UiAction::Backlight:state.backlight=value;break;
      default:break;
    }
  });
  std::vector<std::vector<unsigned char>> gallery;
  for(int dial=0;dial<6;++dial) {
    state.dial=dial;ui.Open(UiPage::Home);Advance(ui,state);
    char name[40];std::snprintf(name,sizeof(name),"home_%d.png",dial);
    gallery.push_back(Frame());Save(output/name,gallery.back());
    CheckText(lv_screen_active());
    spotlight::DialTemplate::HideLiveLayers(ui);
    lv_refr_now(display);
    Save(output/("dial_"+std::to_string(dial)+".png"),Frame());
  }
  state.dial=0;Advance(ui,state);
  state.pose_valid=false;Advance(ui,state);
  Check(FindLabel(lv_screen_active(),"--"),"failed sensor does not report level");
  state.pose_valid=true;state.roll=-179.9f;Advance(ui,state);CheckText(lv_screen_active());
  state.roll=8;Advance(ui,state);
  const int idle_flushes=flushes;Advance(ui,state,200);
  Check(flushes==idle_flushes,"idle attitude screen does not redraw continuously");
  for(int i=0;i<40;++i) {
    state.roll=(i%2?1:-1)*(i+3);state.pitch=i*0.37f;state.battery=i%2?100:7;
    Advance(ui,state);
  }
  state.roll=8;state.pitch=-3.2f;state.battery=78;Advance(ui,state);
  const auto dynamic_frame=pixels;
  ui.Open(UiPage::Settings);Advance(ui,state);ui.Open(UiPage::Home);Advance(ui,state);
  Check(dynamic_frame==pixels,"partial pose/text updates equal a clean screen without stale pixels");
  BufferedTap(ui,state,"语音");
  Check(ui.page()==UiPage::Voice,"12ms tap survives an 80ms render delay");
  Check(ui.page()==UiPage::Voice,"home voice shortcut action");
  state.transcript="打开前杠和顶灯，亮度调到七成";
  state.reply="已为你开启，准备出发。";Advance(ui,state);CheckText(lv_screen_active());
  gallery.push_back(Frame());Save(output/"voice.png",gallery.back());
  const auto short_reply=state.reply;
  auto *exit_label=FindLabel(lv_screen_active(),"退出对话");
  Check(exit_label!=nullptr,"active conversation has an exit button");
  auto *exit_control=lv_obj_get_parent(exit_label);
  lv_obj_get_coords(exit_control,&exit_button);
  const auto active_fill=Fill(exit_control);
  Check(active_fill==Fill(lv_screen_active()),"exit button uses a dark field");
  watch_exit=true;
  state.idle_seconds=30;
  Advance(ui,state);
  CheckText(lv_screen_active());
  const auto quiet_flushes=flushes;
  for(int seconds=30;seconds>0;--seconds) {
    state.idle_seconds=seconds;
    for(int i=0;i<25;++i) {
      state.mic=(i*41+seconds)%285;
      Advance(ui,state,40);
    }
  }
  Check(quiet_flushes==flushes,"no panel writes for 30s with varying ambient noise");
  state.idle_seconds=0;
  Advance(ui,state);
  const auto speaking_flushes=flushes;
  for(int i=0;i<30;++i) {
    state.mic=(i%2?2400:300);
    Advance(ui,state);
  }
  Check(flushes>speaking_flushes,"meter still responds during speech");
  state.phase=3;state.processing="正在识别";Advance(ui,state);
  state.phase=4;Advance(ui,state);
  state.mic=0;state.idle_seconds=0;state.phase=2;state.processing.clear();
  Advance(ui,state);
  state.reply="已开启前杠和顶灯，亮度调整为百分之七十。夜间行车时，请根据道路和周边环境调整灯光。你也可以继续说：关闭顶灯、切换黄光、调低亮度。所有操作都可以直接在屏幕完成。";
  state.reply+=state.reply;Advance(ui,state);
  const auto long_flushes=flushes;
  Advance(ui,state,300);
  Check(long_flushes==flushes,"ellipsized voice text stays idle");
  watch_exit=false;
  state.dialog=false;state.phase=1;Advance(ui,state);
  Check(FindLabel(lv_screen_active(),"开始对话")==exit_label && Fill(exit_control)!=active_fill,
        "inactive dialog offers restart with a different fill");
  Tap(ui,state,"开始对话");
  Check(state.dialog && FindLabel(lv_screen_active(),"退出对话")==exit_label &&
        Fill(exit_control)==active_fill,"restart restores exit label and fill");
  Tap(ui,state,"说“拜拜”退出 · 点击查看对话");
  Check(FindLabel(lv_screen_active(),state.reply)!=nullptr,"full conversation preserves long Chinese reply");
  Save(output/"voice_conversation.png",Frame());
  Pointer(ui,state,240,300,true);
  for(int y=285;y>=160;y-=15)Pointer(ui,state,240,y,true,20);
  Pointer(ui,state,240,160,false);
  auto *reply_label=FindLabel(lv_screen_active(),state.reply);
  Check(lv_obj_get_scroll_y(lv_obj_get_parent(reply_label))>0,"full conversation scrolls with real touch");
  Save(output/"voice_conversation_scrolled.png",Frame());Tap(ui,state,"返回语音");
  state.reply=short_reply;Advance(ui,state);
  Check(state.dialog && state.phase==2,"one tap starts conversation");
  state.mic=2400;Advance(ui,state);Save(output/"voice_listening.png",Frame());
  state.phase=3;state.processing="正在理解你的灯光指令";Advance(ui,state);
  Check(FindLabel(lv_screen_active(),state.processing)!=nullptr,"processing message appears");
  Save(output/"voice_processing.png",Frame());
  const auto before_cancel=actions.size();
  Tap(ui,state,"退出对话");
  Check(ui.page()==UiPage::Home && !state.dialog && actions.size()==before_cancel+1,
        "exit stops listening and leaves the voice page");
  Tap(ui,state,"语音");
  ui.Open(UiPage::Lights);Advance(ui,state);
  Check(!state.dialog && actions.back().action==UiAction::CancelVoice,"leaving voice cancels");
  CheckText(lv_screen_active());gallery.push_back(Frame());Save(output/"lights.png",gallery.back());
  for(int group=0;group<8;++group){
    if(group==4) {
      Tap(ui,state,"辅助灯");CheckText(lv_screen_active());Save(output/"auxiliary.png",Frame());
    }
    const char *labels[]={"前杠灯","A柱直射","A柱侧位","顶灯","前杠内侧","前杠外侧","右侧灯","左侧灯"};
    auto *tile=lv_obj_get_parent(FindLabel(lv_screen_active(),labels[group]));
    Check(lv_obj_get_width(tile)>=180&&lv_obj_get_height(tile)>=88,"large independent lamp targets");
    Tap(ui,state,labels[group]);
    Check(actions.back().action==UiAction::GroupToggle&&actions.back().value==group,"correct physical group");
  }
  Tap(ui,state,"白光 72%");
  Check(ui.page()==UiPage::Modes,"brightness and modes accessible");
  auto *white_button=lv_obj_get_parent(FindLabel(lv_screen_active(),"白光"));
  const auto white_active=Fill(white_button);auto *lights_root=lv_screen_active();
  Tap(ui,state,"黄光");
  Check(state.color==3&&Fill(white_button)!=white_active,"mode highlight updates live");
  Check(lv_screen_active()==lights_root,"mode update does not rebuild page");
  CheckText(lv_screen_active());Save(output/"modes.png",Frame());
  auto *slider=Slider();Check(lv_slider_get_min_value(slider)==0,"brightness supports zero");
  auto CheckSliderRelease=[&](int index,int &value){
    auto *control=Slider(index);lv_area_t a;lv_obj_get_coords(control,&a);
    const int y=(a.y1+a.y2)/2;
    for(int end:{int(a.x2+3),int(a.x1),int(a.x2+3)}) {
      Pointer(ui,state,(a.x1+a.x2)/2,y,true);
      Pointer(ui,state,end,y,true);
      Pointer(ui,state,0,0,false); // Real CHSC6417 lift reports no coordinates.
      Check(value==(end>a.x2?100:lv_slider_get_min_value(control)),
            "slider preserves release position and can move again after minimum");
    }
  };
  CheckSliderRelease(0,state.brightness);
  Pointer(ui,state,235,316,true);
  Pointer(ui,state,255,316,true); // LVGL starts dragging after its movement threshold.
  Check(lv_slider_is_dragged(slider),"real pointer holds brightness slider");
  for(int x=240;x<=325;x+=5) {
    Pointer(ui,state,x,316,true,35);
    Check(lv_screen_active()==lights_root&&Slider()==slider,"slider object stable while dragging");
  }
  state.dial=1;Advance(ui,state);
  Check(lv_screen_active()==lights_root,"dial change defers rebuild during slider hold");
  Check(ui.built_dial()==0&&ui.built_page()==UiPage::Modes,"built getters retain actual screen during deferred build");
  Pointer(ui,state,325,316,false);Advance(ui,state);
  Check(lv_screen_active()!=lights_root,"deferred dial rebuild runs after release");
  Check(ui.built_dial()==1&&ui.built_page()==UiPage::Modes,"built getters advance after actual build");
  ui.Open(UiPage::Home);state.brightness=10;Advance(ui,state);auto *track_root=lv_screen_active();const auto dim=Frame();
  state.brightness=90;Advance(ui,state);
  Check(Frame()!=dim&&lv_screen_active()==track_root,"track brightness ring updates without rebuild");
  Save(output/"track_live_90.png",Frame());
  for(int d:{0,4,5}) {
    state.dial=d;state.battery=-1;Advance(ui,state);
    Check(!FindLabel(lv_screen_active(),"0%"),"unknown battery never becomes zero");
    Check(FindLabel(lv_screen_active(),d==0?"俯仰 -3.2°  ·  电量 --":"--")!=nullptr,"unknown battery placeholder");
  }
  Save(output/"battery_unknown.png",Frame());state.battery=78;state.dial=0;
  ui.Open(UiPage::Settings);Advance(ui,state);
  CheckSliderRelease(0,state.volume);
  CheckSliderRelease(1,state.backlight);
  Check(lv_slider_get_min_value(Slider(0))==0,"volume supports mute");
  Check(lv_slider_get_min_value(Slider(1))==5,"backlight minimum five");
  state.volume=0;Advance(ui,state);Check(lv_slider_get_value(Slider(0))==0,"mute reflects external state");
  CheckText(lv_screen_active());gallery.push_back(Frame());Save(output/"settings.png",gallery.back());
  Tap(ui,state,"水平归零");Check(ui.page()==UiPage::Level,"settings opens level without calibrating");
  Tap(ui,state,"设为水平");Check(actions.back().action==UiAction::Calibrate,"local calibration requested");
  state.level_status=spotlight::LevelStatus::Sampling;Advance(ui,state);
  const auto busy=actions.size();Tap(ui,state,"设为水平");
  Check(actions.size()==busy,"no duplicate level operation");
  state.level_status=spotlight::LevelStatus::Moving;Advance(ui,state);
  Check(FindLabel(lv_screen_active(),"检测到晃动，请重试"),"rejected motion visible");
  state.level_status=spotlight::LevelStatus::Saved;Advance(ui,state);
  CheckText(lv_screen_active());Save(output/"level.png",Frame());
  Tap(ui,state,"返回设置");
  Tap(ui,state,"允许新手机");Check(ui.page()==UiPage::Pairing,"pairing accessible from screen");
  CheckText(lv_screen_active());gallery.push_back(Frame());Save(output/"pairing.png",gallery.back());
  const auto before_pairing=actions.size();Tap(ui,state,"取消");
  Check(ui.page()==UiPage::Settings&&actions.size()==before_pairing,"pairing cancel sends no allow action");
  Tap(ui,state,"允许新手机");Tap(ui,state,"允许绑定");
  Check(ui.page()==UiPage::Settings&&actions.back().action==UiAction::AllowPairing,"pairing requires explicit allow");
  // Exercise actual pointer displacement, including a pause before finger-up.
  ui.Open(UiPage::Home);Advance(ui,state);state.dial=0;Advance(ui,state);
  Pointer(ui,state,315,245,true);
  for(int x=295;x>=135;x-=20)Pointer(ui,state,x,245,true,20);
  Advance(ui,state,100);
  Pointer(ui,state,0,0,false);
  Check(state.dial==1,"touch swipe switches dial");
  const int old_dial=state.dial;Tap(ui,state,"设置");Tap(ui,state,"换表盘");
  Check(ui.page()==UiPage::Home&&state.dial==(old_dial+1)%6,"all dial selection reachable from screen");
  lv_font_glyph_dsc_t glyph{};
  for(uint32_t c:{0x4e00u,0x4f60u,0x9f98u,0x3002u,0xff0cu})
    Check(lv_font_get_glyph_dsc(&sp_cn_20,&glyph,c,0),"20px full CJK font coverage");
  std::vector<unsigned char> sheet(5*side*2*side*4,0);
  for(size_t i=0;i<gallery.size();++i)for(int y=0;y<side;++y)
    std::copy_n(gallery[i].data()+y*side*4,side*4,sheet.data()+(((i/5)*side+y)*5*side+(i%5)*side)*4);
  Save(output/"overview.png",sheet,5*side,2*side);
  Check(flushes>10,"real display flushes occurred");
  std::ofstream report(output/"test-results.txt");
  report<<"PASS: "<<checks<<" assertions; LVGL "<<"9.4.0"<<"; "<<flushes<<" RGB565 display flushes\n";
  report<<"6 dials + Voice/Lights/Settings/Pairing; tap to talk and exit; processing; mode/ring live update; stable slider; ranges; round text bounds; CJK glyphs.\n";
  std::printf("PASS: %d assertions; LVGL %s; %d RGB565 display flushes\n",checks,"9.4.0",flushes);
  return 0;
 }catch(const std::exception &e){std::fprintf(stderr,"FAIL: %s (check %d)\n",e.what(),checks);return 1;}
}
