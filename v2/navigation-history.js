// IN-LIST's History API stores view identifiers only, never records, credentials,
// form values, chat text or API results. Every entry belongs to this document
// and the currently authorized workspace navigation generation.
const KEY='inlistNavigation';
export const routeKey=r=>JSON.stringify(r||null);
const token=()=>globalThis.crypto?.randomUUID?.()||('nav-'+Date.now()+'-'+Math.random().toString(36).slice(2));
export class NavigationHistory{
 constructor(browserHistory=globalThis.history){this.history=browserHistory;this.generation=token();this.sequence=0;}
 current(value=this.history.state){const n=value?.[KEY];return n?.generation===this.generation&&n.route&&typeof n.serial==='number'?n:null;}
 write(route,{replace=false,overlay=null,parent=null}={}){
  // All data in route is assembled by the app, not taken from a URL or user content.
  const n={generation:this.generation,serial:++this.sequence,route,overlay,parent};
  try{this.history[replace?'replaceState':'pushState']({[KEY]:n},'');return n;}catch{return null;}
 }
 record(route,{replace=false}={}){
  const old=this.current();
  if(old&&routeKey(old.route)===routeKey(route))return old;
  return this.write(route,{replace:replace||!old||!!old.overlay,parent:old?.overlay?old.parent:old?.route||null});
 }
 overlay(route,type='dialog'){
  const old=this.current();if(!old||!route)return null;
  if(old.overlay)return old;
  return this.write(route,{overlay:type,parent:old.route});
 }
 closeOverlay(type){
  const old=this.current();if(old?.overlay!==type)return false;
  this.history.back();return true;
 }
 parentIs(route){const old=this.current();return !!old&&!old.overlay&&routeKey(old.parent)===routeKey(route);}
 reset(route){this.generation=token();this.sequence=0;return route?this.write(route,{replace:true}):null;}
 replace(route){const old=this.current();return this.write(route,{replace:true,parent:old?.parent||null});}
}
