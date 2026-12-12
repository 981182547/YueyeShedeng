#include "ui.h"
#include <algorithm>
#include <cmath>
#include <cstdio>

LV_FONT_DECLARE(sp_cn_20);
LV_FONT_DECLARE(sp_cn_26);

namespace spotlight {
namespace {
constexpr uint32_t bg=0x080E16, panel=0x142130, line=0x283A4C;
constexpr uint32_t white=0xEDF4FA, muted=0x91A6BA, green=0x55DFB1;
constexpr uint32_t accents[]={0x62CCF5,0xFF6573,0xFFB05A,0x68B8FF,0x75DDBD,0xBCACF7};
const char *names[]={"越野姿态仪","赛道极速","经典黑橙","美漫蛛网","纯色极简","营地星轨"};
const char *groups[]={"前杠","A柱直射","A柱侧位","顶灯","前杠内侧","前杠外侧","右侧","左侧"};
int Dial(int d) { return (d%6+6)%6; }
lv_obj_t *Box(lv_obj_t *parent,int x,int y,int w,int h,uint32_t color,int radius=18) {
  auto *o=lv_obj_create(parent);
  lv_obj_remove_style_all(o);
  lv_obj_set_pos(o,x,y);lv_obj_set_size(o,w,h);
  lv_obj_set_style_bg_color(o,lv_color_hex(color),0);
  lv_obj_set_style_bg_opa(o,LV_OPA_COVER,0);
  lv_obj_set_style_radius(o,radius,0);
  lv_obj_remove_flag(o,LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_remove_flag(o,LV_OBJ_FLAG_CLICKABLE);
  return o;
}
lv_obj_t *Text(lv_obj_t *parent,int x,int y,int w,const char *s,uint32_t color=white,const lv_font_t *font=&sp_cn_20) {
  auto *o=lv_label_create(parent);
  lv_obj_set_pos(o,x,y);lv_obj_set_width(o,w);
  lv_obj_set_style_text_font(o,font,0);
  lv_obj_set_style_text_color(o,lv_color_hex(color),0);
  lv_obj_set_style_text_align(o,LV_TEXT_ALIGN_CENTER,0);
  lv_obj_remove_flag(o,LV_OBJ_FLAG_CLICKABLE);
  lv_label_set_text(o,s);
  return o;
}
void Label(lv_obj_t *o,const char *s) {
  if(o && std::string(lv_label_get_text(o))!=s)lv_label_set_text(o,s);
}
void Callback(lv_obj_t *o,lv_event_code_t code,std::function<void()> fn) {
  auto *call=new std::function<void()>(std::move(fn));
  lv_obj_add_event_cb(o,[](lv_event_t *e){
    (*static_cast<std::function<void()>*>(lv_event_get_user_data(e)))();
  },code,call);
  lv_obj_add_event_cb(o,[](lv_event_t *e){
    delete static_cast<std::function<void()>*>(lv_event_get_user_data(e));
  },LV_EVENT_DELETE,call);
}
lv_obj_t *Ring(lv_obj_t *root,int x,int y,int size,uint32_t color,int width,int start,int end) {
  auto *o=lv_arc_create(root);
  lv_obj_remove_style_all(o);
  lv_obj_set_pos(o,x,y);lv_obj_set_size(o,size,size);
  lv_arc_set_rotation(o,0);lv_arc_set_bg_angles(o,start,end);
  lv_obj_set_style_arc_color(o,lv_color_hex(color),LV_PART_MAIN);
  lv_obj_set_style_arc_width(o,width,LV_PART_MAIN);
  lv_obj_set_style_arc_rounded(o,true,LV_PART_MAIN);
  lv_obj_remove_flag(o,LV_OBJ_FLAG_CLICKABLE);
  return o;
}
void Battery(char *out,size_t size,int battery) {
  if(battery<0)std::snprintf(out,size,"--");
  else std::snprintf(out,size,"%d%%",std::clamp(battery,0,100));
}
}
void ProductUi::Init(std::function<void(UiAction,int)> action) {
  action_=std::move(action);Build();
}
void ProductUi::Send(UiAction action,int value) {if(action_)action_(action,value);}
void ProductUi::StopVoice() {
  if(!voice_held_)return;
  voice_held_=false;
  state_.phase=3;
  Send(UiAction::VoiceStop);
  Paint();
}
void ProductUi::Open(UiPage page) {
  if(page==page_)return;
  if(page_==UiPage::Voice) {
    voice_held_=false;
    Send(UiAction::CancelVoice);
  }
  page_=page;repaint_=true;
}
lv_obj_t *ProductUi::Button(lv_obj_t *parent,int x,int y,int w,int h,const char *text,uint32_t fill,std::function<void()> tap) {
  auto *o=Box(parent,x,y,w,h,fill,h/2);
  lv_obj_add_flag(o,LV_OBJ_FLAG_CLICKABLE);
  lv_obj_set_ext_click_area(o,4);
  lv_obj_set_style_bg_color(o,lv_color_hex(0x344A60),LV_STATE_PRESSED);
  lv_obj_set_style_border_color(o,lv_color_hex(line),0);
  lv_obj_set_style_border_width(o,1,0);
  auto *label=Text(o,0,0,w,text);
  lv_obj_center(label);
  Callback(o,LV_EVENT_CLICKED,std::move(tap));
  return o;
}
void ProductUi::Status() {
  const auto accent=accents[Dial(state_.dial)];
  auto *brand=Text(root_,140,43,200,"SPOTLIGHT",accent,&lv_font_montserrat_16);
  lv_obj_set_style_text_letter_space(brand,3,0);
  status_=Text(root_,75,71,330,"",muted);
}
void ProductUi::Navigation() {
  auto *nav=Box(root_,93,387,294,58,0x111D2A,29);
  lv_obj_set_style_border_color(nav,lv_color_hex(line),0);
  lv_obj_set_style_border_width(nav,1,0);
  Button(nav,3,3,94,52,"灯光",page_==UiPage::Lights?0x25485F:0x111D2A,[this]{Open(UiPage::Lights);});
  Button(nav,100,3,94,52,page_==UiPage::Home?"语音":"主页",page_==UiPage::Voice?0x25485F:0x111D2A,[this]{Open(page_==UiPage::Home?UiPage::Voice:UiPage::Home);});
  Button(nav,197,3,94,52,"设置",page_==UiPage::Settings?0x25485F:0x111D2A,[this]{Open(UiPage::Settings);});
}
void ProductUi::Build() {
  auto *old=root_;
  root_=lv_obj_create(nullptr);lv_obj_remove_style_all(root_);
  lv_obj_set_size(root_,480,480);
  lv_obj_set_style_bg_color(root_,lv_color_hex(bg),0);
  lv_obj_set_style_bg_opa(root_,LV_OPA_COVER,0);
  lv_obj_set_style_text_font(root_,&sp_cn_20,0);
  lv_obj_remove_flag(root_,LV_OBJ_FLAG_SCROLLABLE);
  status_=main_value_=secondary_=voice_status_=transcript_=reply_=mic_label_=mic_button_=meter_=nullptr;
  voice_ring_=horizon_line_=nullptr;
  horizon_valid_=false;
  conversation_=conversation_transcript_=conversation_reply_=conversation_heading_=nullptr;
  for(auto &o:group_buttons_)o=nullptr;
  for(auto &o:group_labels_)o=nullptr;
  for(auto &o:mode_buttons_)o=nullptr;
  for(auto &o:track_segments_)o=nullptr;
  for(auto &o:slider_values_)o=nullptr;
  for(auto &o:slider_objects_)o=nullptr;
  if(page_==UiPage::Home)BuildHome();
  else if(page_==UiPage::Voice)BuildVoice();
  else if(page_==UiPage::Lights)BuildLights();
  else if(page_==UiPage::Settings)BuildSettings();
  else BuildPairing();
  if(page_!=UiPage::Pairing)Navigation();
  lv_screen_load(root_);
  if(old)lv_obj_delete(old);
  repaint_=false;Paint();
  built_dial_=Dial(state_.dial);built_page_=page_;++render_generation_;
}
void ProductUi::BuildHome() {
  const int d=Dial(state_.dial);
  const auto accent=accents[d];
  if(d==3) {
    for(int ring=0;ring<5;++ring)Ring(root_,18+ring*20,18+ring*20,444-ring*40,ring%2?0x173A56:0x382737,1,0,359);
    for(int i=0;i<16;++i) {
      const double a=i*3.14159265/8;
      Box(root_,int(238+215*std::cos(a)),int(238+215*std::sin(a)),4,4,accent,2);
    }
  } else if(d==5) {
    for(int i=0;i<31;++i) {
      const double a=i*2.399963,r=135+(i*43)%90;
      Box(root_,int(240+r*std::cos(a)),int(240+r*std::sin(a)),i%3?2:4,i%3?2:4,i%2?0x627F9F:0x8176AB,2);
    }
    Ring(root_,16,16,448,0x44315F,8,185,345);
    Ring(root_,27,27,426,0x225859,3,5,146);
  } else if(d!=4) {
    Ring(root_,18,18,444,0x203041,2,0,359);
    if(d==1) {
      for(int i=0;i<23;++i)track_segments_[i]=Ring(root_,29,29,422,accent,7,137+i*12,143+i*12);
    } else {
      Ring(root_,28,28,424,accent,3,204,336);
      Ring(root_,28,28,424,0x31404D,3,24,80);
    }
  } else {
    Ring(root_,27,27,426,0x17352F,1,0,359);
    Box(root_,219,147,42,3,accent,2);
  }
  Status();
  Text(root_,100,109,280,names[d],accent,&sp_cn_26);
  if(d==0) {
    auto *horizon=Box(root_,155,155,170,146,0x102330,73);
    Ring(horizon,15,3,140,0x2D4C5D,1,0,359);
    horizon_line_=lv_line_create(horizon);
    lv_obj_set_style_line_color(horizon_line_,lv_color_hex(accent),0);
    lv_obj_set_style_line_width(horizon_line_,2,0);
    main_value_=Text(horizon,0,36,170,"",white,&lv_font_montserrat_48);
    Text(horizon,0,99,170,"横滚",muted);
    secondary_=Text(root_,80,300,320,"",muted);
  } else {
    main_value_=Text(root_,70,181,340,"",white,&lv_font_montserrat_48);
    Text(root_,90,255,300,(d==4||d==5)?"设备电量":"灯光亮度",muted);
    secondary_=Text(root_,75,294,330,"",muted);
  }
  Button(root_,137,335,206,43,"进入语音助手",panel,[this]{Open(UiPage::Voice);});
  Callback(root_,LV_EVENT_PRESSED,[this]{
    auto *indev=lv_indev_active();if(!indev)return;
    lv_point_t point;lv_indev_get_point(indev,&point);
    swipe_x_=point.x;swipe_y_=point.y;swipe_active_=true;
  });
  Callback(root_,LV_EVENT_PRESS_LOST,[this]{swipe_active_=false;});
  Callback(root_,LV_EVENT_RELEASED,[this]{
    auto *indev=lv_indev_active();if(!indev||!swipe_active_)return;
    swipe_active_=false;
    lv_point_t point;lv_indev_get_point(indev,&point);
    const int dx=point.x-swipe_x_,dy=point.y-swipe_y_;
    if(std::abs(dx)>=50&&std::abs(dx)>std::abs(dy))
      Send(UiAction::Dial,(Dial(state_.dial)+(dx<0?1:5))%6);
  });
}
void ProductUi::BuildVoice() {
  Status();
  Text(root_,120,109,240,"语音助手",white,&sp_cn_26);
  voice_status_=Text(root_,65,151,350,"",accents[Dial(state_.dial)]);
  lv_obj_set_height(voice_status_,32);lv_label_set_long_mode(voice_status_,LV_LABEL_LONG_DOT);
  auto *card=Box(root_,68,185,344,108,panel,20);
  lv_obj_add_flag(card,LV_OBJ_FLAG_CLICKABLE);
  Callback(card,LV_EVENT_CLICKED,[this]{ShowConversation();});
  transcript_=Text(card,16,10,312,"按住下方麦克风说话",white);
  lv_obj_set_height(transcript_,32);lv_label_set_long_mode(transcript_,LV_LABEL_LONG_DOT);
  reply_=Text(card,16,45,312,"",muted);
  lv_obj_set_height(reply_,32);lv_label_set_long_mode(reply_,LV_LABEL_LONG_DOT);
  Text(card,16,75,312,"点击查看完整对话",muted);
  voice_ring_=Ring(root_,93,291,78,0x31566A,3,40,320);
  meter_=lv_bar_create(root_);lv_obj_set_pos(meter_,176,299);lv_obj_set_size(meter_,128,3);
  lv_bar_set_range(meter_,0,100);lv_obj_remove_flag(meter_,LV_OBJ_FLAG_CLICKABLE);
  lv_obj_set_style_bg_color(meter_,lv_color_hex(green),LV_PART_INDICATOR);
  mic_button_=Box(root_,108,311,264,60,0x25445A,30);
  lv_obj_add_flag(mic_button_,LV_OBJ_FLAG_CLICKABLE);
  lv_obj_remove_flag(mic_button_,LV_OBJ_FLAG_PRESS_LOCK);
  lv_obj_remove_flag(mic_button_,LV_OBJ_FLAG_SCROLL_ON_FOCUS);
  lv_obj_set_ext_click_area(mic_button_,2);
  mic_label_=Text(mic_button_,0,0,264,"按住说话");lv_obj_center(mic_label_);
  Callback(mic_button_,LV_EVENT_PRESSED,[this]{
    if(voice_held_)return;
    if(!state_.voice || !state_.wifi || !state_.factory_ready) {
      Send(UiAction::VoiceStart); // Application explains why capture is unavailable.
      return;
    }
    voice_held_=true;state_.phase=2;
    Send(UiAction::VoiceStart);Paint();
  });
  Callback(mic_button_,LV_EVENT_RELEASED,[this]{StopVoice();});
  Callback(mic_button_,LV_EVENT_PRESS_LOST,[this]{StopVoice();});
}
void ProductUi::ShowConversation() {
  if(conversation_)return;
  conversation_=Box(root_,0,0,480,480,bg,0);
  lv_obj_add_flag(conversation_,LV_OBJ_FLAG_CLICKABLE);
  Text(conversation_,100,66,280,"完整对话",white,&sp_cn_26);
  auto *scroll=Box(conversation_,65,124,350,243,panel,22);
  lv_obj_add_flag(scroll,LV_OBJ_FLAG_CLICKABLE);
  lv_obj_add_flag(scroll,LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_set_scroll_dir(scroll,LV_DIR_VER);
  lv_obj_set_scrollbar_mode(scroll,LV_SCROLLBAR_MODE_ACTIVE);
  Text(scroll,15,12,320,"你说",green);
  conversation_transcript_=Text(scroll,18,47,314,"",white);
  lv_obj_set_style_text_align(conversation_transcript_,LV_TEXT_ALIGN_LEFT,0);
  conversation_heading_=Text(scroll,15,90,320,"助手回复",green);
  conversation_reply_=Text(scroll,18,125,314,"",white);
  lv_obj_set_style_text_align(conversation_reply_,LV_TEXT_ALIGN_LEFT,0);
  Button(conversation_,155,387,170,55,"返回语音",panel,[this]{
    auto *old=conversation_;
    conversation_=conversation_transcript_=conversation_reply_=conversation_heading_=nullptr;
    lv_obj_delete(old);
  });
  PaintConversation();
}
void ProductUi::PaintConversation() {
  if(!conversation_)return;
  Label(conversation_transcript_,state_.transcript.empty()?"等待你的语音指令":state_.transcript.c_str());
  Label(conversation_reply_,!state_.error.empty()?state_.error.c_str():state_.reply.empty()?state_.processing.empty()?"等待助手回复":state_.processing.c_str():state_.reply.c_str());
  lv_obj_update_layout(conversation_transcript_);
  lv_obj_align_to(conversation_heading_,conversation_transcript_,LV_ALIGN_OUT_BOTTOM_MID,0,18);
  lv_obj_align_to(conversation_reply_,conversation_heading_,LV_ALIGN_OUT_BOTTOM_MID,0,9);
}
void ProductUi::BuildLights() {
  Status();
  Text(root_,120,109,240,"灯光控制",white,&sp_cn_26);
  const char *modes[]={"白光","黄光","日行","爆闪"};
  for(int i=0;i<4;++i)mode_buttons_[i]=Button(root_,65+i*89,153,83,44,modes[i],panel,[this,i]{const int a[]={1,3,2,4};Send(UiAction::Mode,a[i]);});
  for(int i=0;i<8;++i) {
    const int row=i/4,col=i%4;
    group_buttons_[i]=Button(root_,65+col*89,208+row*57,83,49,groups[i],panel,[this,i]{Send(UiAction::GroupToggle,i);});
    lv_obj_set_style_radius(group_buttons_[i],13,0);
    group_labels_[i]=lv_obj_get_child(group_buttons_[i],0);
  }
  Slider(335,"亮度",state_.brightness,UiAction::Brightness);
}
lv_obj_t *ProductUi::Slider(int y,const char *text,int value,UiAction action) {
  const int slot=action==UiAction::Brightness?0:action==UiAction::Volume?1:2;
  Text(root_,76,y-7,76,text,muted);
  slider_values_[slot]=Text(root_,355,y-7,66,"",white,&lv_font_montserrat_16);
  auto *slider=lv_slider_create(root_);slider_objects_[slot]=slider;
  lv_obj_remove_flag(slider,LV_OBJ_FLAG_ADV_HITTEST);
  lv_obj_add_flag(slider,LV_OBJ_FLAG_PRESS_LOCK);
  lv_obj_set_pos(slider,167,y+4);lv_obj_set_size(slider,176,10);
  lv_slider_set_range(slider,action==UiAction::Backlight?5:0,100);
  lv_slider_set_value(slider,value,LV_ANIM_OFF);
  lv_obj_set_style_bg_color(slider,lv_color_hex(line),LV_PART_MAIN);
  lv_obj_set_style_bg_color(slider,lv_color_hex(accents[Dial(state_.dial)]),LV_PART_INDICATOR);
  lv_obj_set_style_bg_color(slider,lv_color_hex(white),LV_PART_KNOB);
  lv_obj_set_style_pad_all(slider,8,LV_PART_KNOB);
  lv_obj_set_ext_click_area(slider,18);
  Callback(slider,LV_EVENT_VALUE_CHANGED,[this,slider,action,slot]{
    const int value=lv_slider_get_value(slider);
    char text[16];std::snprintf(text,sizeof(text),"%d%%",value);Label(slider_values_[slot],text);
    Send(action,value);
  });
  return slider;
}
void ProductUi::BuildSettings() {
  Status();
  Text(root_,120,109,240,"设备设置",white,&sp_cn_26);
  Slider(173,"音量",state_.volume,UiAction::Volume);
  Slider(231,"屏幕",state_.backlight,UiAction::Backlight);
  Button(root_,85,278,150,53,"更换手机",panel,[this]{Open(UiPage::Pairing);});
  Button(root_,245,278,150,53,"切换表盘",panel,[this]{Send(UiAction::Dial,(Dial(state_.dial)+1)%6);Open(UiPage::Home);});
  Text(root_,78,345,324,"Wi-Fi 请在手机设备页配置",muted);
}
void ProductUi::BuildPairing() {
  Text(root_,130,61,220,"手机绑定",muted);
  Text(root_,100,101,280,"确认更换手机",white,&sp_cn_26);
  auto *card=Box(root_,73,158,334,144,panel,24);
  Text(card,17,19,300,"允许附近的新手机绑定\n新手机绑定成功后\n旧手机的授权将失效",white);
  Text(root_,100,310,280,"仅在你确认后开放绑定",muted);
  Button(root_,90,351,140,57,"取消",panel,[this]{Open(UiPage::Settings);});
  Button(root_,244,351,146,57,"允许绑定",0x285A50,[this]{Send(UiAction::AllowPairing);Open(UiPage::Settings);});
}
void ProductUi::Update(const UiState &state) {
  if(Dial(state.dial)!=Dial(state_.dial))repaint_=true;
  state_=state;
  bool dragging=false;
  for(auto *slider:slider_objects_)if(slider&&lv_slider_is_dragged(slider))dragging=true;
  if(repaint_&&!dragging&&!voice_held_)Build();else Paint();
}
void ProductUi::Paint() {
  PaintConversation();
  char text[192],battery[16];Battery(battery,sizeof(battery),state_.battery);
  const auto accent=accents[Dial(state_.dial)];
  if(status_) {
    std::snprintf(text,sizeof(text),"%s · %s",state_.ble?"手机已连接":"手机未连接",state_.voice?"语音在线":state_.wifi?"云端连接中":"等待配网");
    Label(status_,text);
  }
  if(main_value_) {
    const int d=Dial(state_.dial);
    if(d==0)std::snprintf(text,sizeof(text),"%+.0f°",state_.roll);
    else if(d==4||d==5)std::snprintf(text,sizeof(text),"%s",battery);
    else std::snprintf(text,sizeof(text),"%d%%",std::clamp(state_.brightness,0,100));
    Label(main_value_,text);
  }
  if(horizon_line_) {
    const double a=std::clamp(double(state_.roll),-65.,65.)*3.14159265/180.;
    const lv_point_precise_t first{int32_t(85-53*std::cos(a)),int32_t(84-53*std::sin(a))};
    const lv_point_precise_t last{int32_t(85+53*std::cos(a)),int32_t(84+53*std::sin(a))};
    if(!horizon_valid_ || first.x!=horizon_points_[0].x || first.y!=horizon_points_[0].y ||
       last.x!=horizon_points_[1].x || last.y!=horizon_points_[1].y) {
      lv_obj_invalidate(horizon_line_);
      horizon_points_[0]=first;horizon_points_[1]=last;horizon_valid_=true;
      lv_line_set_points(horizon_line_,horizon_points_,2);
    }
  }
  if(secondary_) {
    if(Dial(state_.dial)==0)std::snprintf(text,sizeof(text),"俯仰 %+.1f°  ·  电量 %s",state_.pitch,battery);
    else std::snprintf(text,sizeof(text),"%s  ·  电量 %s",state_.mask?"灯光已开启":"灯光已关闭",battery);
    Label(secondary_,text);
  }
  for(int i=0;i<23;++i)if(track_segments_[i])
    lv_obj_set_style_arc_color(track_segments_[i],lv_color_hex(i*100<std::clamp(state_.brightness,0,100)*23?accent:0x28303C),LV_PART_MAIN);
  if(voice_status_) {
    const char *status[]={"连接后即可使用","准备就绪","正在聆听 · 松手发送","正在处理，请稍候","正在播报","语音暂不可用"};
    const bool listening=voice_held_||state_.phase==2;
    const char *s=listening?status[2]:!state_.factory_ready?"设备等待出厂登记":!state_.wifi?"请先连接 Wi-Fi":!state_.voice?"正在连接语音服务":state_.phase==3&&!state_.processing.empty()?state_.processing.c_str():status[std::clamp(state_.phase,0,5)];
    Label(voice_status_,s);
    Label(transcript_,state_.transcript.empty()?"按住下方麦克风说话":state_.transcript.c_str());
    Label(reply_,!state_.error.empty()?state_.error.c_str():state_.reply.c_str());
    Label(mic_label_,listening?"松手结束并发送":state_.phase==3||state_.phase==4?"按住打断并说话":"按住说话");
    lv_obj_set_style_bg_color(mic_button_,lv_color_hex(listening?0x1D6554:0x25445A),0);
    const int level=std::clamp(state_.mic/30,0,100);
    lv_bar_set_value(meter_,listening?level:0,LV_ANIM_OFF);
    lv_obj_set_style_arc_color(voice_ring_,lv_color_hex(listening?green:0x284151),LV_PART_MAIN);
    lv_obj_set_style_arc_width(voice_ring_,listening?3+level/20:2,LV_PART_MAIN);
    lv_arc_set_bg_angles(voice_ring_,40,listening?100+level*2:320);
  }
  const int acts[]={1,3,2,4};
  for(int i=0;i<4;++i)if(mode_buttons_[i]) {
    const bool active=state_.color==acts[i];
    lv_obj_set_style_bg_color(mode_buttons_[i],lv_color_hex(active?0x28546A:panel),0);
    lv_obj_set_style_border_color(mode_buttons_[i],lv_color_hex(active?accent:line),0);
    lv_obj_set_style_text_color(lv_obj_get_child(mode_buttons_[i],0),lv_color_hex(active?white:muted),0);
  }
  for(int i=0;i<8;++i)if(group_buttons_[i]) {
    const auto bits=(state_.mask>>(i*4))&7;
    lv_obj_set_style_bg_color(group_buttons_[i],lv_color_hex(bits?(state_.flash&(1<<i)?0x69422F:bits&4?0x69532E:0x274D63):panel),0);
    lv_obj_set_style_text_color(group_labels_[i],lv_color_hex(bits?white:muted),0);
  }
  const int values[]={state_.brightness,state_.volume,state_.backlight};
  for(int i=0;i<3;++i)if(slider_objects_[i]&&!lv_slider_is_dragged(slider_objects_[i])) {
    lv_slider_set_value(slider_objects_[i],values[i],LV_ANIM_OFF);
    std::snprintf(text,sizeof(text),"%d%%",int(lv_slider_get_value(slider_objects_[i])));Label(slider_values_[i],text);
  }
}
} // namespace spotlight
