import React from 'react';
import {Linking, View} from 'react-native';
import {Button, C, Icon, T, u} from './base';
import {model} from '../model';

/** The full-screen block for a build below the server's minimum. There is no getting past it but updating. */
export function UpdateRequired() {
  const open = () => { try { if (model.updateUrl) void Linking.openURL(model.updateUrl).catch(() => {}); } catch { /* the instruction below still tells them what to do */ } };
  return (
    <View style={{flex: 1, backgroundColor: C.night, alignItems: 'center', justifyContent: 'center', padding: u(40)}}>
      <Icon name="lark" size={90} />
      <T size={26} bold style={{marginTop: u(16)}}>Time to update Sofalark</T>
      <T size={16} color={C.quiet} style={{marginTop: u(10), maxWidth: u(560), textAlign: 'center'}}>
        This version is out of date and a few things have stopped working. Update Sofalark from the Amazon Appstore on this device to keep watching.
      </T>
      <View style={{marginTop: u(22)}}><Button first strong text="Open the Appstore" onPress={open} /></View>
    </View>
  );
}
