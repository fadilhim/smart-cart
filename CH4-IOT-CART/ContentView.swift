//
//  ContentView.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import SwiftData



struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @StateObject private var companion: CompanionClient
    
    public init(modelContext: ModelContext) {
        _companion = StateObject(wrappedValue: CompanionClient(modelContext: modelContext))
    }
    
    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                HStack (spacing: 0) {
                    // LEFT SIDE
                    VStack {
                        Text("easycart")
                                .font(.system(size: 25, weight: .bold))
                                .foregroundColor(.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 40)
                                .padding(.top, 40)
                                .padding(.bottom, 20)
                        
                        Spacer()
                       
                        Text("Scan Items")
                            .font(.system(size: 32, weight: .bold))
                            .padding(10)
                        
                        Text("Hold the barcode inside the frame to scan items")
                            .font(.system(size: 17))
                            .padding(.bottom, 40)
                        
                        //PLACEHOLDER RECTANGLE FOR CAMERA
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color.background)
                            .frame(maxWidth: 368, maxHeight: 368)
                            .padding(.bottom, 40)
                       
                        Text("Move the barcode closer!")
                            .font(.system(size: 17))
                            .padding(.bottom, 40)
                        
                        Spacer()
                        
                        //use toolbar instead
                        HStack (spacing: 16){
                                Button(action: {print("Map tapped")})
                                    {
                                        Image(systemName: "map.fill")
                                            .font(.system(size: 20, weight: .semibold))//is it semibold
                                            .foregroundColor(.text)
                                            .frame(width: 48, height: 48)
                                            .background(.ultraThinMaterial) //still cant get that glassmorhpic look
                                            .clipShape(Circle())
                                    }
                            Button(action: {
                                    print("List tapped")
                                }) {
                                    Image(systemName: "checklist")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundColor(.text)
                                        .frame(width: 48, height: 48)
                                        .background(.ultraThinMaterial)
                                        .clipShape(Circle())
                                }
                            
                            }
                        .padding(.bottom, 40)
                        
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 40)
                   
                    }
                    .foregroundStyle(.white)
                    .background(.primaryGreen)
                    .frame(width: geometry.size.width * 0.4)
                  
                    //RIGHT SIDE
                    ZStack{
                        Rectangle()
                            .fill(Color.tertiaryGrey)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .ignoresSafeArea()
                        VStack{
                            Text("My Cart")
                                .font(.system(size: 32, weight: .bold))
                                .foregroundStyle(Color.primaryGreen)
                            
                            Text("View your scanned items")
                                .font(.system(size: 20))
                                .foregroundStyle(Color.text)
                            
                            Spacer()
                            
                            Image(
                               systemName: "cart"
                            )
                            .font(.system(size: 100))
                            .foregroundStyle(Color.secondaryText)
                            
                            Text("Scan your first item to get started")
                                .font(.largeTitle)
                                .foregroundStyle(Color.secondaryText)
                            
                                                       
                            VStack{
                                Rectangle()
                                    .fill(Color.accent)
                                    .frame(maxWidth: .infinity, maxHeight: 128)
                                    .ignoresSafeArea()
                            }
                        }
                    }
                }
            }
            
//            if companion.isConnected {
//                CompanionCartListView()
//                    .navigationTitle("Connected Cart")
//            } else {
//                QRScannerView(modelContext: modelContext)
//            }
        }
    }
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: GroceryItem.self, configurations: config)
    
    return ContentView(modelContext: container.mainContext)
        .modelContainer(container)
}
