import assert from 'node:assert/strict';
import {NavigationHistory,routeKey} from '../navigation-history.js';
class FakeHistory{constructor(){this.items=[null];this.i=0;}get state(){return this.items[this.i]}pushState(v){this.items.splice(++this.i);this.items[this.i]=v;}replaceState(v){this.items[this.i]=v;}back(){if(this.i)this.i--;}forward(){if(this.i<this.items.length-1)this.i++;}}
const browser=new FakeHistory(),h=new NavigationHistory(browser);
const picker={kind:'picker'},dashboard={kind:'app',org:'qa',page:'dashboard',company:null,peer:null},attendance={...dashboard,page:'attendance'},chat={...dashboard,page:'chat'},peer={...chat,peer:'peer'};
h.record(picker);h.record(dashboard);h.record(attendance);assert.equal(browser.items.length,3);
h.record(attendance);assert.equal(browser.items.length,3);
h.overlay(attendance,'dialog');assert(h.current().overlay==='dialog');h.overlay(attendance,'dialog');assert.equal(browser.items.length,4);
assert(h.closeOverlay('dialog'));assert.equal(routeKey(h.current().route),routeKey(attendance));
browser.back();assert.equal(routeKey(h.current().route),routeKey(dashboard));browser.forward();assert.equal(routeKey(h.current().route),routeKey(attendance));
h.overlay(attendance,'menu');h.record(chat);assert.equal(routeKey(h.current().route),routeKey(chat));assert.equal(h.current().overlay,null);
h.record(peer);assert(h.parentIs(chat));browser.back();assert.equal(routeKey(h.current().route),routeKey(chat));browser.forward();assert.equal(routeKey(h.current().route),routeKey(peer));
const prior=browser.state;h.reset({kind:'auth',mode:'login'});assert.equal(h.current(prior),null);browser.back();assert.equal(h.current(),null);
console.log('PASS V92 route history, same-screen dedupe, overlay close, parent, forward, and obsolete generation denial.');
